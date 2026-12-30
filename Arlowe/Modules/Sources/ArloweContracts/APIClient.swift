import Darwin
import Foundation

extension API {
    /// Where the app serves the API: `~/Library/Application Support/Arlowe/ctl.sock`, next to settings.json. The one
    /// definition, for the server (`SocketServer.defaultSocketURL`) and its clients alike.
    public static var defaultSocketURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Arlowe", directoryHint: .isDirectory)
            .appending(path: "ctl.sock")
    }
}

/// A client for the socket API (web/openapi.yaml), for the command line tool: one request per connection, JSON in and out,
/// failures sorted into the few kinds a caller acts on differently.
///
/// **Blocking**, like `UnixSocket` underneath: each call connects, writes, and waits for the whole answer (at most
/// `timeout` per read). A command line tool does nothing else while it waits, so that's the simplest correct shape.
/// Never call it on the app's main actor: the server answers there, so the call would wait for itself.
///
/// Not for event streams (`GET /v1/events`): those never complete.
public struct APIClient: Sendable {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// No socket file, or nobody listening on it (a stale file left by a crash): the app isn't running.
        case notRunning
        /// The API answered with an error (web/content/docs/api/index.mdx ▸ Errors). `code` is for programs, `message` for people.
        case api(status: Int, code: String, message: String)
        /// The exchange failed some other way: no answer in time, the app hung up early, an answer that isn't HTTP.
        case transport(String)
        /// A successful answer whose body isn't the JSON the caller expected (a client/app version mismatch, or a bug).
        case unexpectedBody(String)

        public var description: String {
            switch self {
            case .notRunning: "Arlowe Audio Router isn't running."
            case .api(_, _, let message): message
            case .transport(let reason): "Couldn't talk to Arlowe Audio Router: \(reason)."
            case .unexpectedBody(let reason): "Arlowe Audio Router answered something unexpected: \(reason)."
            }
        }
    }

    public let socketPath: String
    /// Seconds a single read may wait. The app answers in milliseconds; this only bounds a hung app.
    public let timeout: TimeInterval

    public init(socketPath: String = API.defaultSocketURL.path, timeout: TimeInterval = 5) {
        self.socketPath = socketPath
        self.timeout = timeout
    }

    // MARK: Typed calls

    /// `GET` and decode the JSON answer.
    public func get<Value: Decodable>(_ target: String, as type: Value.Type = Value.self) throws(Failure) -> Value {
        try decode(type, from: request("GET", target))
    }

    /// `PUT` a JSON body and decode the JSON answer (the routes answer with what they changed).
    public func put<Value: Decodable>(_ target: String, body: some Encodable, as type: Value.Type = Value.self)
        throws(Failure) -> Value {
        try decode(type, from: request("PUT", target, body: encode(body)))
    }

    /// `PUT` a JSON body when the answer isn't needed (or is `204 No Content`).
    public func put(_ target: String, body: some Encodable) throws(Failure) {
        _ = try request("PUT", target, body: encode(body))
    }

    /// `DELETE`. The API answers `204`, also when there was nothing to delete.
    public func delete(_ target: String) throws(Failure) {
        _ = try request("DELETE", target)
    }

    /// Everything the app knows: `GET /v1/state`.
    public func state() throws(Failure) -> API.State {
        try get("/v1/state")
    }

    // MARK: Raw exchange

    /// One request; the answer's body when the status is 2xx, else the API's error as `.api`.
    public func request(_ method: String, _ target: String, body: Data? = nil) throws(Failure) -> Data {
        let response = try send(method, target, body: body)
        guard (200..<300).contains(response.status) else { throw Self.failure(for: response) }
        return response.body
    }

    /// One request and its answer, whatever the status.
    func send(_ method: String, _ target: String, body: Data? = nil) throws(Failure) -> HTTPResponseReader.Response {
        let fd = try connect(receiveTimeout: timeout)
        defer { close(fd) }

        var head = "\(method) \(target) HTTP/1.1\r\nHost: localhost\r\n"
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        head += "\r\n"
        do throws(UnixSocket.Failure) {
            try UnixSocket.writeAll(fd, Data(head.utf8) + (body ?? Data()))
        } catch {
            throw .transport(error.description)
        }

        var reader = HTTPResponseReader()
        do throws(HTTPResponseReader.Failure) {
            while let chunk = UnixSocket.readSome(fd) {
                reader.append(chunk)
                if let response = try reader.response(closed: false) { return response }
            }
            // Closed or timed out: whatever arrived must be the whole answer, or it's an error.
            guard let response = try reader.response(closed: true) else { throw HTTPResponseReader.Failure(description: "no answer") }
            return response
        } catch {
            throw .transport(error.description)
        }
    }

    // MARK: Streams

    /// `GET` a Server-Sent Events route (`/v1/events`) and hand each event to `onEvent` as it comes, until the app
    /// closes the stream (it quit), nothing arrives for `idleTimeout` (the app sends a keep-alive every 15 s, so it's
    /// gone), or `onEvent` returns false. Returns normally in all three cases; an error answer throws `.api`.
    public func events(_ target: String, idleTimeout: TimeInterval = 45,
                onEvent: (ServerSentEventParser.Event) -> Bool) throws(Failure) {
        let fd = try connect(receiveTimeout: idleTimeout)
        defer { close(fd) }
        do throws(UnixSocket.Failure) {
            try UnixSocket.writeAll(fd, Data("GET \(target) HTTP/1.1\r\nHost: localhost\r\nAccept: text/event-stream\r\n\r\n".utf8))
        } catch {
            throw .transport(error.description)
        }

        var reader = EventStreamReader()
        while let chunk = UnixSocket.readSome(fd) {
            for event in reader.append(chunk) {
                guard onEvent(event) else { return }
            }
            if let refusal = reader.refusal(closed: false) { throw Self.failure(for: refusal) }
        }
        if reader.status == nil { throw .transport("no answer") }
        if let refusal = reader.refusal(closed: true) { throw Self.failure(for: refusal) }
    }

    // MARK: Helpers

    private func connect(receiveTimeout: TimeInterval) throws(Failure) -> Int32 {
        do throws(UnixSocket.Failure) {
            return try UnixSocket.connect(path: socketPath, receiveTimeout: receiveTimeout)
        } catch {
            if let code = error.errorCode, Self.notRunningErrors.contains(code) { throw .notRunning }
            throw .transport(error.description)
        }
    }

    /// `connect()` errors that mean nobody serves the socket. `ENOTSOCK`: something that isn't a socket sits at the
    /// path (Raycast treats it the same way).
    static let notRunningErrors: Set<Int32> = [ENOENT, ECONNREFUSED, ENOTSOCK]

    /// A non-2xx answer as `.api`. Every API error has the `{"error": {code, message}}` body; anything else (an empty
    /// body from a very different version, say) still becomes `.api`, with a code made from the status.
    static func failure(for response: HTTPResponseReader.Response) -> Failure {
        if let body = try? JSONDecoder().decode(APIErrorBody.self, from: response.body) {
            return .api(status: response.status, code: body.error.code, message: body.error.message)
        }
        return .api(status: response.status, code: "http_\(response.status)", message: "HTTP status \(response.status)")
    }

    /// One path segment, percent-encoded so any device UID or bundle ID fits in a path (UIDs can hold spaces, commas
    /// and colons). Everything but RFC 3986's unreserved characters is encoded, like JavaScript's
    /// `encodeURIComponent`, which Raycast uses; the server decodes each segment.
    public static func pathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    /// `A–Z a–z 0–9 - . _ ~`, spelled out: `CharacterSet.alphanumerics` would let non-ASCII letters through unencoded.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private func encode(_ value: some Encodable) throws(Failure) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            return try encoder.encode(value)
        } catch {
            // Only for values JSON can't hold (a NaN volume): a bug in the caller, reported rather than sent.
            throw .unexpectedBody("couldn't encode the request: \(error)")
        }
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws(Failure) -> Value {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw .unexpectedBody("\(error)")
        }
    }
}
