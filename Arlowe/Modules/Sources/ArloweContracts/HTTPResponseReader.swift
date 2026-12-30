import Foundation

/// Collects the bytes of one HTTP/1.1 response and says when it's complete: the client side of what
/// `HTTPResponse.serialized()` writes.
///
/// The server always sends `Content-Length` and `Connection: close` (web/content/docs/api/index.mdx ▸ Connecting). So a response is
/// complete as soon as `Content-Length` bytes of body have arrived, without waiting for the hang-up; and a hang-up
/// before that means it was cut short. Without a `Content-Length` (not something the API sends for a normal request)
/// the body runs until the connection closes.
///
/// Pure: no socket. `APIClient` feeds it what it reads; tests feed it bytes directly.
struct HTTPResponseReader {
    struct Response: Equatable, Sendable {
        let status: Int
        let body: Data
    }

    struct Failure: Error, Equatable, CustomStringConvertible {
        let description: String
    }

    private var bytes = Data()

    mutating func append(_ chunk: Data) {
        bytes.append(chunk)
    }

    /// The response once it's complete; nil while more bytes are needed. `closed`: the connection has ended (or the
    /// read timed out), so no more bytes will come: then an incomplete response is an error instead of nil.
    func response(closed: Bool) throws(Failure) -> Response? {
        let separator = Data("\r\n\r\n".utf8)
        guard let headEnd = bytes.firstRange(of: separator) else {
            if closed {
                throw Failure(description: bytes.isEmpty ? "no answer" : "the answer ended inside its head")
            }
            return nil
        }
        guard let status = UnixSocket.statusCode(in: bytes) else {
            throw Failure(description: "the answer isn't an HTTP response")
        }

        let head = String(decoding: bytes[bytes.startIndex..<headEnd.lowerBound], as: UTF8.self)
        let body = bytes[headEnd.upperBound...]
        guard let length = Self.contentLength(in: head) else {
            return closed ? Response(status: status, body: Data(body)) : nil
        }
        if body.count >= length {
            return Response(status: status, body: Data(body.prefix(length)))
        }
        if closed {
            throw Failure(description: "the answer was cut short: \(body.count) of \(length) bytes")
        }
        return nil
    }

    /// The `Content-Length` header's value. Header names are case-insensitive; the status line (first line) is skipped.
    static func contentLength(in head: String) -> Int? {
        for line in head.split(separator: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard name.caseInsensitiveCompare("Content-Length") == .orderedSame else { continue }
            return Int(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}
