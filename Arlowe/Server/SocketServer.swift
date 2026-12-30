import ArloweContracts
import ArloweCore
import Darwin
import Foundation
import Network

/// Serves the HTTP API on a Unix domain socket: `~/Library/Application Support/Arlowe/ctl.sock`.
///
/// **Why a Unix socket, not localhost TCP:** it's a file, so ordinary file permissions decide who may connect. We set
/// it to `0600`: only this user. Any process can reach a TCP port on localhost, including web pages in a browser.
/// No port to pick or collide with either. Node (Raycast) and curl both speak HTTP over it:
/// `curl --unix-socket <path> http://localhost/v1/state` (the host name is required by curl but ignored).
///
/// **Flow of one request:** accept → read chunks into `HTTPRequestParser` → on `.complete`, call the handler on the
/// main actor → write the response → close. One request per connection (`Connection: close`), and a client that
/// doesn't finish its request within `requestTimeout` gets a 408.
///
/// **Event streams** (`HTTPResponse.events`, for `GET /v1/events`): the head goes out at once, then every string the
/// stream yields, for as long as it runs. The connection ends when the stream finishes, the client hangs up (we keep
/// reading just to notice), a write fails, or the server stops. Each of those cancels the task reading the stream,
/// which tells its producer (via `AsyncStream`'s `onTermination`) to drop the subscriber. A comment line every
/// `keepAliveInterval` makes a vanished client show up as a failed write, rather than living on forever.
///
/// **Startup safety:** the socket file outlives a crashed Arlowe Audio Router, and binding fails while it exists. So `start()`
/// first tries to connect to it: if someone answers, another Arlowe Audio Router is running (e.g. the /Applications copy
/// next to an Xcode run) and we leave it alone; if nobody does, the file is stale and is removed.
@MainActor
final class SocketServer {
    typealias Handler = @MainActor (HTTPRequest) -> HTTPResponse

    enum StartError: Error, Equatable, CustomStringConvertible {
        case pathTooLong(String)
        case anotherInstanceRunning(String)
        case listenerFailed(String)
        /// The socket's parent directory exists but isn't owned by us, or its mode isn't 0700. We refuse to start
        /// rather than silently tighten it, because loose perms on this folder let any process on the box speak to
        /// Arlowe's API, and that may be the sign of something worth investigating.
        case directoryNotPrivate(path: String, mode: UInt16, ownerUID: UInt32)

        var description: String {
            switch self {
            case .pathTooLong(let path): "Socket path is too long for a Unix socket: \(path)"
            case .anotherInstanceRunning(let path): "Another Arlowe Audio Router is already serving \(path)"
            case .listenerFailed(let reason): "Couldn't open the API socket: \(reason)"
            case .directoryNotPrivate(let path, let mode, let uid):
                "The API socket's folder isn't private: \(path) is mode 0\(String(mode & 0o777, radix: 8)) (should be 0700), owner is \(uid == getuid() ? "yours" : "uid \(uid)"). Set it to 0700 and owned by you, then relaunch."
            }
        }
    }

    /// `~/Library/Application Support/Arlowe/ctl.sock`, next to settings.json. Defined in ArloweContracts
    /// (APIClient.swift) so the server and its clients can't disagree about it.
    static var defaultSocketURL: URL { API.defaultSocketURL }

    let socketURL: URL
    private let handler: Handler
    private let requestTimeout: Duration
    private let keepAliveInterval: Duration
    /// Hard upper bound on concurrent connections (Phase 16.4). SSE streams count against it. New accepts past the
    /// cap are cancelled before a request lands, so there's no HTTP body for the client; the socket just resets.
    private let maxConnections: Int
    /// Soft upper bound on an SSE connection's pending-write queue (Phase 16.4). A client that stops reading has its
    /// exchange closed when queued-but-unsent bytes cross this, to keep one stalled subscriber from growing our
    /// memory indefinitely. Only streaming writes are tracked; one-shot responses are already bounded by their body
    /// size (HTTPRequestParser.maxBodyBytes).
    private let maxStreamingPendingBytes: Int
    private var listener: NWListener?
    private var exchanges: [ObjectIdentifier: Exchange] = [:]

    /// Last time we emitted the "connection cap reached" warning. Rate-limit the log so a chatty client can't flood
    /// the system log.
    private var lastCapWarning: ContinuousClock.Instant?

    var isListening: Bool { listener != nil }
    var connectionCount: Int { exchanges.count }

    init(socketURL: URL = SocketServer.defaultSocketURL, requestTimeout: Duration = .seconds(5),
         keepAliveInterval: Duration = .seconds(15), maxConnections: Int = 32,
         maxStreamingPendingBytes: Int = 256 * 1024, handler: @escaping Handler) {
        self.socketURL = socketURL
        self.requestTimeout = requestTimeout
        self.keepAliveInterval = keepAliveInterval
        self.maxConnections = maxConnections
        self.maxStreamingPendingBytes = maxStreamingPendingBytes
        self.handler = handler
    }

    /// Opens the socket. Returns once it accepts connections, or throws.
    func start() async throws {
        guard listener == nil else { return }
        let path = socketURL.path

        // `sockaddr_un.sun_path` is a fixed 104-byte C array, including the terminating NUL.
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            throw StartError.pathTooLong(path)
        }
        try Self.ensurePrivateDirectory(at: socketURL.deletingLastPathComponent().path)
        if FileManager.default.fileExists(atPath: path) {
            if Self.isAcceptingConnections(at: path) { throw StartError.anotherInstanceRunning(path) }
            unlink(path)  // stale: left by a crash or kill -9
        }

        // Stream parameters over a Unix endpoint. `.tcp` here just means "reliable byte stream"; there is no TCP
        // on a Unix socket, the kernel connects the two ends directly.
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: path)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw StartError.listenerFailed(String(describing: error))
        }

        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }

        // Wait for `.ready` (socket bound and listening) or `.failed`, whichever comes first.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            var resumed = false
            listener.stateUpdateHandler = { state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready:
                        // Only this user may connect. (The folder is in ~/Library, which is already private, so
                        // there's no window where someone else could connect before this runs.)
                        chmod(path, 0o600)
                        Log.api.info("API listening on \(path, privacy: .public)")
                        if !resumed { resumed = true; continuation.resume() }
                    case .failed(let error):
                        Log.api.error("API socket failed: \(String(describing: error), privacy: .public)")
                        listener.cancel()
                        if !resumed { resumed = true; continuation.resume(throwing: StartError.listenerFailed(String(describing: error))) }
                    default:
                        break
                    }
                }
            }
            listener.start(queue: .main)
        }
        self.listener = listener
    }

    /// Closes the socket and every open connection, and removes the socket file.
    func stop() {
        guard let listener else { return }
        listener.cancel()
        self.listener = nil
        for exchange in exchanges.values { exchange.close() }
        exchanges = [:]
        unlink(socketURL.path)
        Log.api.info("API stopped")
    }

    // MARK: - Connections

    /// One connection's state: the connection, its parser, its timeout, and for an event stream its two tasks.
    @MainActor
    private final class Exchange {
        let connection: NWConnection
        var parser = HTTPRequestParser()
        var timeout: Task<Void, Never>?
        /// Reads the event stream and writes each event (event streams only).
        var streaming: Task<Void, Never>?
        var keepAlive: Task<Void, Never>?
        let startedAt = ContinuousClock.now
        private(set) var isClosed = false

        /// Bytes handed to `connection.send` on this exchange whose completion hasn't fired yet. Only moved by
        /// streaming writes (`send(_:)`); one-shot responses don't need the accounting.
        private(set) var pendingStreamingBytes: Int = 0
        /// When this exchange's pending-write queue is allowed to grow before we close it. 0 or negative = no cap.
        private let maxPendingBytes: Int

        init(_ connection: NWConnection, maxPendingBytes: Int = Int.max) {
            self.connection = connection
            self.maxPendingBytes = maxPendingBytes
        }

        func close() {
            guard !isClosed else { return }
            isClosed = true
            timeout?.cancel()
            streaming?.cancel()
            keepAlive?.cancel()
            connection.cancel()
        }

        /// Ends a streamed response gracefully: an empty final message after everything already queued, and the close
        /// only once that's handed to the kernel. A plain `close()` (`connection.cancel()`) would throw away writes
        /// still queued, so the client could miss the last events.
        func finish() {
            guard !isClosed else { return }
            keepAlive?.cancel()
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }

        /// Writes part of a streamed response; a failed write (the client is gone) closes the exchange. Backpressure
        /// (Phase 16.4): if our in-flight queue would cross `maxPendingBytes`, close immediately rather than let a
        /// stalled subscriber grow memory without bound.
        func send(_ data: Data) {
            guard !isClosed else { return }
            if maxPendingBytes > 0, pendingStreamingBytes + data.count > maxPendingBytes {
                Log.api.warning("Dropping SSE subscriber: \(self.pendingStreamingBytes + data.count, privacy: .public) bytes queued, cap is \(self.maxPendingBytes, privacy: .public)")
                close()
                return
            }
            pendingStreamingBytes += data.count
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pendingStreamingBytes = max(0, self.pendingStreamingBytes - data.count)
                    if error != nil { self.close() }
                }
            })
        }
    }

    private func accept(_ connection: NWConnection) {
        if exchanges.count >= maxConnections {
            // Over the cap: drop the new connection on the floor. The socket resets without an HTTP response (the
            // request hasn't been read yet, and HTTP has no "429 Too Many Connections" that'd apply before any body
            // on the wire). Warn at most once every 30 s.
            connection.cancel()
            let now = ContinuousClock.now
            if lastCapWarning == nil || now - (lastCapWarning ?? now) >= .seconds(30) {
                Log.api.warning("API connection cap reached (\(self.maxConnections, privacy: .public)); dropping new connections")
                lastCapWarning = now
            }
            return
        }
        let id = ObjectIdentifier(connection)
        let exchange = Exchange(connection, maxPendingBytes: maxStreamingPendingBytes)
        exchanges[id] = exchange

        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.forget(id)
                default: break
                }
            }
        }
        exchange.timeout = Task { [weak self, requestTimeout] in
            try? await Task.sleep(for: requestTimeout)
            guard !Task.isCancelled else { return }
            self?.respond(id, .error(.requestTimeout, reason: "request not complete within \(requestTimeout)"), request: nil)
        }
        connection.start(queue: .main)
        receive(id)
    }

    /// Reads the next chunk and feeds the parser; schedules itself again until the request is complete.
    private func receive(_ id: ObjectIdentifier) {
        guard let connection = exchanges[id]?.connection else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let exchange = self.exchanges[id] else { return }
                if let data, !data.isEmpty {
                    switch exchange.parser.append(data) {
                    case .needMore:
                        break
                    case .complete(let request):
                        self.respond(id, self.handler(request), request: request)
                        return
                    case .invalid(let status, let reason):
                        self.respond(id, .error(status, reason: reason), request: nil)
                        return
                    }
                }
                if isComplete || error != nil {
                    // The client hung up (or the read failed) before sending a whole request: nothing to answer.
                    exchange.close()
                    return
                }
                self.receive(id)
            }
        }
    }

    private func respond(_ id: ObjectIdentifier, _ response: HTTPResponse, request: HTTPRequest?) {
        guard let exchange = exchanges[id] else { return }
        exchange.timeout?.cancel()
        let elapsed = ContinuousClock.now - exchange.startedAt
        let line = request.map { "\($0.method) \($0.path)" } ?? "(invalid request)"
        Log.api.info("\(line, privacy: .public) → \(response.status.code)\(response.events == nil ? "" : ", streaming", privacy: .public) (\(elapsed.formatted(.units(allowed: [.milliseconds], width: .narrow))))")

        if let events = response.events {
            stream(events, head: response.serializedStreamHead(), on: id, exchange: exchange, line: line)
            return
        }

        // `.finalMessage` + `isComplete`: this is all we'll send; close once the bytes are handed to the kernel.
        exchange.connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                                 completion: .contentProcessed { _ in
            MainActor.assumeIsolated { exchange.close() }
        })
    }

    private func stream(_ events: AsyncStream<String>, head: Data, on id: ObjectIdentifier, exchange: Exchange, line: String) {
        exchange.send(head)
        exchange.streaming = Task { [weak exchange] in
            for await event in events {
                exchange?.send(Data(event.utf8))
            }
            // The stream ended on its own (the producer finished it), or the task was cancelled because the exchange
            // closed. Either way, finish: after a close it does nothing.
            exchange?.finish()
        }
        // An SSE comment (a line starting with ':'); clients ignore it.
        exchange.keepAlive = Task { [weak exchange, keepAliveInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: keepAliveInterval)
                guard !Task.isCancelled else { return }
                exchange?.send(Data(": keep-alive\n\n".utf8))
            }
        }
        watchForHangUp(id, line: line)
    }

    /// Reads (and ignores) whatever the client sends after its request, only to notice when it closes the connection.
    private func watchForHangUp(_ id: ObjectIdentifier, line: String) {
        guard let exchange = exchanges[id] else { return }
        exchange.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let exchange = self.exchanges[id], !exchange.isClosed else { return }
                if isComplete || error != nil {
                    let duration = ContinuousClock.now - exchange.startedAt
                    Log.api.info("\(line, privacy: .public): client closed the stream after \(duration.formatted(.units(allowed: [.seconds], width: .narrow)))")
                    exchange.close()
                } else {
                    self.watchForHangUp(id, line: line)
                }
            }
        }
    }

    private func forget(_ id: ObjectIdentifier) {
        exchanges[id]?.close()
        exchanges[id] = nil
    }

    // MARK: - Stale socket check

    /// Does something accept connections on the socket at `path`? A plain BSD `connect`, closed right away.
    nonisolated static func isAcceptingConnections(at path: String) -> Bool {
        guard let fd = try? UnixSocket.connect(path: path) else { return false }
        close(fd)
        return true
    }

    // MARK: - Private-directory check

    /// Makes sure the socket's parent folder exists, is owned by us, and has mode 0700. Creates it with the right
    /// perms if it's missing; when it exists and is owned by us but wider than 0700, tightens it in place (a fresh
    /// install from before this guard inherited `Application Support`'s default 0755, so refusing would strand
    /// every existing user on a one-time chmod). Refuses only when the folder is owned by someone else, which is
    /// the real security concern this check exists for.
    nonisolated static func ensurePrivateDirectory(at path: String) throws {
        var info = stat()
        if lstat(path, &info) == 0 {
            let isDir = (info.st_mode & S_IFMT) == S_IFDIR
            let mode = info.st_mode & 0o777
            guard isDir else {
                throw StartError.directoryNotPrivate(path: path, mode: mode, ownerUID: info.st_uid)
            }
            guard info.st_uid == getuid() else {
                throw StartError.directoryNotPrivate(path: path, mode: mode, ownerUID: info.st_uid)
            }
            if mode != 0o700 {
                guard chmod(path, 0o700) == 0 else {
                    throw StartError.listenerFailed("Couldn't tighten \(path) to 0700: \(String(cString: strerror(errno)))")
                }
            }
            return
        }
        // Doesn't exist: create it, intermediates included, and chmod the leaf to 0700 (createDirectory's
        // `attributes` applies only to the leaf). The intermediate `Application Support` is already there.
        do {
            try FileManager.default.createDirectory(
                atPath: path, withIntermediateDirectories: true,
                attributes: [.posixPermissions: NSNumber(value: 0o700)]
            )
        } catch {
            throw StartError.listenerFailed("Couldn't create \(path): \(error.localizedDescription)")
        }
        // Verify what we just made matches (defence against a race between stat and createDirectory).
        if lstat(path, &info) == 0 {
            if (info.st_mode & 0o777) != 0o700 || info.st_uid != getuid() {
                throw StartError.directoryNotPrivate(path: path, mode: info.st_mode & 0o777, ownerUID: info.st_uid)
            }
        }
    }
}
