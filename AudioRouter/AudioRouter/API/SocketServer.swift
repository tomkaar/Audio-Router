import Darwin
import Foundation
import Network

/// Serves the HTTP API on a Unix domain socket: `~/Library/Application Support/AudioRouter/ctl.sock`.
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
/// **Startup safety:** the socket file outlives a crashed AudioRouter, and binding fails while it exists. So `start()`
/// first tries to connect to it: if someone answers, another AudioRouter is running (e.g. the /Applications copy
/// next to an Xcode run) and we leave it alone; if nobody does, the file is stale and is removed.
@MainActor
final class SocketServer {
    typealias Handler = @MainActor (HTTPRequest) -> HTTPResponse

    enum StartError: Error, Equatable, CustomStringConvertible {
        case pathTooLong(String)
        case anotherInstanceRunning(String)
        case listenerFailed(String)

        var description: String {
            switch self {
            case .pathTooLong(let path): "Socket path is too long for a Unix socket: \(path)"
            case .anotherInstanceRunning(let path): "Another AudioRouter is already serving \(path)"
            case .listenerFailed(let reason): "Couldn't open the API socket: \(reason)"
            }
        }
    }

    /// `~/Library/Application Support/AudioRouter/ctl.sock`, next to settings.json.
    static var defaultSocketURL: URL {
        RulesStore.defaultFileURL.deletingLastPathComponent().appending(path: "ctl.sock")
    }

    let socketURL: URL
    private let handler: Handler
    private let requestTimeout: Duration
    private let keepAliveInterval: Duration
    private var listener: NWListener?
    private var exchanges: [ObjectIdentifier: Exchange] = [:]

    var isListening: Bool { listener != nil }

    init(socketURL: URL = SocketServer.defaultSocketURL, requestTimeout: Duration = .seconds(5),
         keepAliveInterval: Duration = .seconds(15), handler: @escaping Handler) {
        self.socketURL = socketURL
        self.requestTimeout = requestTimeout
        self.keepAliveInterval = keepAliveInterval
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
        try? FileManager.default.createDirectory(at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)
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

        init(_ connection: NWConnection) {
            self.connection = connection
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

        /// Writes part of a streamed response; a failed write (the client is gone) closes the exchange.
        func send(_ data: Data) {
            guard !isClosed else { return }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard error != nil else { return }
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        let exchange = Exchange(connection)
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
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8.prefix(capacity - 1))  // the rest stays zero: NUL-terminated
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return result == 0
    }
}
