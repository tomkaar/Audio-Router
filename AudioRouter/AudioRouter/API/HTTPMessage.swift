import Foundation

// The small subset of HTTP/1.1 the socket API needs (RFC 9112), as plain values.
//
// Why by hand: Network.framework gives us the socket but no HTTP server, and Raycast's side
// (`http.request({ socketPath })` in Node) speaks ordinary HTTP/1.1. One request per connection, JSON bodies with a
// `Content-Length`: that's a few hundred lines, against a dependency that does far more than we'd use.

/// A status code with its standard reason phrase.
struct HTTPStatus: Hashable, Sendable, CustomStringConvertible {
    let code: Int
    let reason: String

    static let ok = HTTPStatus(code: 200, reason: "OK")
    static let accepted = HTTPStatus(code: 202, reason: "Accepted")
    static let noContent = HTTPStatus(code: 204, reason: "No Content")
    static let badRequest = HTTPStatus(code: 400, reason: "Bad Request")
    static let notFound = HTTPStatus(code: 404, reason: "Not Found")
    static let methodNotAllowed = HTTPStatus(code: 405, reason: "Method Not Allowed")
    static let conflict = HTTPStatus(code: 409, reason: "Conflict")
    static let requestTimeout = HTTPStatus(code: 408, reason: "Request Timeout")
    static let contentTooLarge = HTTPStatus(code: 413, reason: "Content Too Large")
    static let headersTooLarge = HTTPStatus(code: 431, reason: "Request Header Fields Too Large")
    static let internalServerError = HTTPStatus(code: 500, reason: "Internal Server Error")
    static let notImplemented = HTTPStatus(code: 501, reason: "Not Implemented")
    static let versionNotSupported = HTTPStatus(code: 505, reason: "HTTP Version Not Supported")

    var description: String { "\(code) \(reason)" }
}

/// Header fields. Names are case-insensitive in HTTP (`Content-Length` = `content-length`), so they're stored
/// lowercased. A repeated field keeps its last value; the API never relies on repeats.
struct HTTPHeaders: Equatable, Sendable {
    private var fields: [String: String] = [:]

    init(_ pairs: [(String, String)] = []) {
        for (name, value) in pairs { self[name] = value }
    }

    subscript(name: String) -> String? {
        get { fields[name.lowercased()] }
        set { fields[name.lowercased()] = newValue }
    }

    var count: Int { fields.count }
}

/// A complete, parsed request.
struct HTTPRequest: Equatable, Sendable {
    /// "GET", "PUT", "DELETE"… (case-sensitive in HTTP, so "get" is not "GET").
    let method: String
    /// The raw path, still percent-encoded, e.g. "/v1/rules/com.apple.Music".
    let path: String
    /// Path segments, percent-decoded: ["v1", "rules", "com.apple.Music"]. What the routes match on.
    let pathSegments: [String]
    /// Query parameters, percent-decoded. Unused by v1, parsed so a `?` never breaks routing.
    let query: [String: String]
    let headers: HTTPHeaders
    let body: Data
}

/// A response, ready to be turned into bytes.
struct HTTPResponse: Equatable, Sendable {
    var status: HTTPStatus
    /// Extra headers, in order. `Content-Length` and `Connection` are added by `serialized()`.
    var headers: [(name: String, value: String)]
    var body: Data
    /// Set for a Server-Sent Events response: instead of `body`, the server sends each string from this stream as it
    /// comes, and keeps the connection open until the stream ends or the client hangs up (which cancels it).
    var events: AsyncStream<String>?

    init(status: HTTPStatus, headers: [(name: String, value: String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// A Server-Sent Events response (`text/event-stream`). Each element must be one or more complete events, e.g.
    /// `"event: state\ndata: {…}\n\n"`; see `HTTPResponse.event(_:data:)`.
    static func eventStream(_ events: AsyncStream<String>) -> HTTPResponse {
        var response = HTTPResponse(status: .ok, headers: [
            ("Content-Type", "text/event-stream; charset=utf-8"),
            ("Cache-Control", "no-cache"),
        ])
        response.events = events
        return response
    }

    /// One SSE event: a name and a single line of data (compact JSON has no newlines; a blank line ends the event).
    static func event(_ name: String, data: String) -> String {
        precondition(!data.contains("\n"), "SSE data with a newline would need one data: line per line")
        return "event: \(name)\ndata: \(data)\n\n"
    }

    /// A JSON response. Keys sorted, so output is stable (easy to read, and to compare in tests).
    static func json(_ value: some Encodable, status: HTTPStatus = .ok) throws -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return HTTPResponse(
            status: status,
            headers: [("Content-Type", "application/json; charset=utf-8")],
            body: try encoder.encode(value)
        )
    }

    /// The bytes on the wire:
    /// ```
    /// HTTP/1.1 200 OK\r\n
    /// Content-Type: application/json; charset=utf-8\r\n
    /// Content-Length: 11\r\n
    /// Connection: close\r\n
    /// \r\n
    /// {"ok":true}
    /// ```
    /// Always `Connection: close`: one request per connection, so the client reads until we hang up and we never
    /// need keep-alive bookkeeping. `Content-Length` lets it know the body is complete even before that.
    func serialized() -> Data {
        var head = "HTTP/1.1 \(status.code) \(status.reason)\r\n"
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8) + body
    }

    /// The head of a streamed response: no `Content-Length`, because the length isn't known. With `Connection: close`
    /// the body simply runs until the connection closes, which HTTP/1.1 allows for responses (chunked encoding would
    /// be the other way; it's more work and buys us nothing, since a stream is the last thing on its connection).
    func serializedStreamHead() -> Data {
        var head = "HTTP/1.1 \(status.code) \(status.reason)\r\n"
        for (name, value) in headers {
            head += "\(name): \(value)\r\n"
        }
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8)
    }

    static func == (lhs: HTTPResponse, rhs: HTTPResponse) -> Bool {
        lhs.status == rhs.status && lhs.body == rhs.body
            && lhs.headers.map(\.name) == rhs.headers.map(\.name) && lhs.headers.map(\.value) == rhs.headers.map(\.value)
    }
}
