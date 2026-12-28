import Darwin
import Foundation
import Synchronization

/// The host's connection to the running Arlowe Audio Router (13.2.3), over the socket API (App/Server/BrowserRoutes.swift):
///
/// - **Commands stream:** a thread of its own holds `GET /v1/browsers/{id}/commands` open, and passes each `command`
///   event to the extension. While the stream is open Arlowe Audio Router counts the browser as connected. When it drops
///   (Arlowe Audio Router quit or restarted, or nothing came for `streamIdleTimeout`, so the connection is dead), the thread
///   waits `retryDelay` and connects again, for as long as the host runs.
/// - **Sessions:** the extension's latest list is kept, and sent with `PUT /v1/browsers/{id}/sessions` when it
///   arrives and again after every (re)connect, so a restarted Arlowe Audio Router gets it back without the extension
///   noticing. Sends run one at a time on a serial queue, each with the newest list.
/// - **Status:** the extension is told `{"type":"status","connected":…}` whenever that changes, so it can say when
///   Arlowe Audio Router isn't running.
///
/// Threads and a lock rather than async/await: the host is a small command-line process with blocking reads (stdin,
/// the stream), and each thread does one thing.
final class HostBridge: Sendable {
    struct Configuration: Sendable {
        var socketPath: String
        /// This host's ID for the connection, made up at start (a UUID).
        var id: String = UUID().uuidString
        var browser: NativeHost.Browser
        var retryDelay: TimeInterval = 2
        /// Longer than the server's keep-alive interval (15 s): a stream that's silent this long is dead.
        var streamIdleTimeout: TimeInterval = 40
    }

    private struct State {
        var latestSessions: Data?
        var connected = false
        var stopped = false
        var streamFD: Int32 = -1
        var loggedFailure = false
    }

    let configuration: Configuration
    /// Writes one JSON message to the extension (framed, on stdout). Called from the bridge's threads.
    private let toExtension: @Sendable (Data) -> Void
    private let state = Mutex(State())
    private let sending = DispatchQueue(label: "com.tommyk.Arlowe.host.sessions")
    private let sendingArtwork = DispatchQueue(label: "com.tommyk.Arlowe.host.artwork")
    private let artworkSlots = DispatchSemaphore(value: BrowserArtwork.capacity)

    init(_ configuration: Configuration, toExtension: @escaping @Sendable (Data) -> Void) {
        self.configuration = configuration
        self.toExtension = toExtension
    }

    var isConnected: Bool { state.withLock { $0.connected } }

    /// Starts holding the commands stream, on its own thread.
    func start() {
        let thread = Thread { [self] in streamLoop() }
        thread.name = "Arlowe Audio Router host: commands stream"
        thread.start()
    }

    /// Stops reconnecting and closes the stream (tests; the host itself just exits).
    func stop() {
        let fd = state.withLock { state in
            state.stopped = true
            return state.streamFD
        }
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }  // wakes the blocked read
    }

    /// The extension's newest sessions, as the PUT body `{"sessions":[…]}`. Sent now if connected, else after the
    /// next connect.
    func submit(sessionsBody: Data) {
        state.withLock { $0.latestSessions = sessionsBody }
        sending.async { [self] in sendLatest() }
    }

    /// Artwork is disposable when disconnected, and its queue never delays playback updates.
    func submit(artworkBody: Data) {
        guard isConnected, artworkSlots.wait(timeout: .now()) == .success else { return }
        sendingArtwork.async { [self] in
            defer { artworkSlots.signal() }
            guard isConnected, let body = BrowserArtwork.bodyForLocalAPI(artworkBody) else { return }
            let target = "/v1/browsers/\(configuration.id)/artwork"
            do {
                let status = try UnixSocket.request("PUT", target, body: body, socketPath: configuration.socketPath)
                if status != 204 { Log.browser.error("Native host: PUT artwork returned \(status)") }
            } catch {
                Log.browser.error("Native host: PUT artwork failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: - Sessions

    private var sessionsTarget: String { "/v1/browsers/\(configuration.id)/sessions" }

    private func sendLatest() {
        let (connected, body) = state.withLock { ($0.connected, $0.latestSessions) }
        guard connected, let body else { return }
        do {
            let status = try UnixSocket.request("PUT", sessionsTarget, body: body, socketPath: configuration.socketPath)
            // 409: the stream dropped meanwhile; the next connect sends the list again. Anything else is a bug.
            if status != 204 && status != 409 {
                Log.browser.error("Native host: PUT sessions → \(status)")
            }
        } catch {
            Log.browser.error("Native host: PUT sessions failed: \(error.description, privacy: .public)")
        }
    }

    // MARK: - Commands stream

    private func streamLoop() {
        while !state.withLock({ $0.stopped }) {
            holdStream()
            setConnected(false)
            Thread.sleep(forTimeInterval: configuration.retryDelay)
        }
    }

    /// One connection: open the stream, pass its events on, return when it ends.
    private func holdStream() {
        let fd: Int32
        do {
            fd = try UnixSocket.connect(path: configuration.socketPath, receiveTimeout: configuration.streamIdleTimeout)
            try UnixSocket.writeAll(fd, Data(Self.streamRequest(configuration).utf8))
        } catch {
            logFailureOnce("Arlowe Audio Router isn't reachable (\(error.description)); retrying every \(configuration.retryDelay) s")
            return
        }
        let stopped = state.withLock { state in
            state.streamFD = fd
            return state.stopped
        }
        defer {
            state.withLock { $0.streamFD = -1 }
            close(fd)
        }
        guard !stopped else { return }

        var head = Data()
        var parser = ServerSentEventParser()
        var headDone = false
        while let chunk = UnixSocket.readSome(fd) {
            var body = chunk
            if !headDone {
                head.append(chunk)
                guard let end = head.firstRange(of: Data("\r\n\r\n".utf8)) else { continue }
                let status = UnixSocket.statusCode(in: head)
                guard status == 200 else {
                    // An Arlowe Audio Router without the browser API (404), or one refusing the ID (400).
                    logFailureOnce("Arlowe Audio Router answered \(status.map(String.init) ?? "?") to the commands stream")
                    return
                }
                headDone = true
                body = Data(head[end.upperBound...])
            }
            for event in parser.append(body) { handle(event) }
        }
        // The read ended: Arlowe Audio Router closed the stream (quit, restart) or the connection went silent.
    }

    private func handle(_ event: ServerSentEventParser.Event) {
        switch event.name {
        case "connected":
            state.withLock { $0.loggedFailure = false }
            Log.browser.info("Native host connected to Arlowe Audio Router as \(self.configuration.id, privacy: .public)")
            setConnected(true)
            sending.async { [self] in sendLatest() }  // Arlowe Audio Router may have restarted: give it the list again
        case "command", "artwork-request":
            if let message = Self.extensionMessage(from: event.data, type: event.name) { toExtension(message) }
        default:
            break
        }
    }

    private func setConnected(_ connected: Bool) {
        let changed = state.withLock { state in
            defer { state.connected = connected }
            return state.connected != connected
        }
        if changed { toExtension(Self.statusMessage(connected: connected)) }
    }

    private func logFailureOnce(_ message: String) {
        let first = state.withLock { state in
            defer { state.loggedFailure = true }
            return !state.loggedFailure
        }
        if first { Log.browser.info("Native host: \(message, privacy: .public)") }
    }

    // MARK: - Messages (pure)

    /// The stream's request, with the browser app in the query (percent-encoded: the server only decodes).
    static func streamRequest(_ configuration: Configuration) -> String {
        var query: [String] = []
        if let bundleID = configuration.browser.bundleID { query.append("bundleID=\(encode(bundleID))") }
        if let name = configuration.browser.name { query.append("name=\(encode(name))") }
        let target = "/v1/browsers/\(configuration.id)/commands" + (query.isEmpty ? "" : "?" + query.joined(separator: "&"))
        return "GET \(target) HTTP/1.1\r\nHost: localhost\r\nAccept: text/event-stream\r\n\r\n"
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? ""
    }

    /// Add the event's type to the JSON object sent to the extension.
    static func extensionMessage(from data: String, type: String) -> Data? {
        guard var object = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any] else { return nil }
        object["type"] = type
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func statusMessage(connected: Bool) -> Data {
        Data(#"{"connected":\#(connected),"type":"status"}"#.utf8)
    }
}
