import Foundation

/// One `GET` of a Server-Sent Events route, as its bytes arrive: the HTTP head first (the status says whether a stream
/// follows), then events. Pure, so it's tested with plain bytes; `APIClient.events` feeds it from the socket.
///
/// A stream's answer has no `Content-Length` (it runs until the connection closes). An error answer (`404`, …) is an
/// ordinary response with one, kept whole so the caller can read the API's error from it.
struct EventStreamReader {
    /// The answer's status, once its head has arrived.
    private(set) var status: Int?
    private var bytes = Data()  // everything until the head ends, and all of an error answer
    private var parser = ServerSentEventParser()

    /// Adds a chunk; returns the events it completed (none until the head is in, none for an error answer).
    mutating func append(_ chunk: Data) -> [ServerSentEventParser.Event] {
        if status == 200 { return parser.append(chunk) }
        bytes.append(chunk)
        guard status == nil, let end = bytes.firstRange(of: Data("\r\n\r\n".utf8)) else { return [] }
        status = UnixSocket.statusCode(in: bytes) ?? 0
        guard status == 200 else { return [] }
        let body = Data(bytes[end.upperBound...])
        bytes = Data()
        return parser.append(body)
    }

    /// An error answer, once it's complete (`closed`: the connection ended, so whatever arrived is all of it). nil
    /// while it's a stream, or still arriving.
    func refusal(closed: Bool) -> HTTPResponseReader.Response? {
        guard let status, status != 200 else { return nil }
        var reader = HTTPResponseReader()
        reader.append(bytes)
        return (try? reader.response(closed: closed)) ?? (closed ? .init(status: status, body: Data()) : nil)
    }
}
