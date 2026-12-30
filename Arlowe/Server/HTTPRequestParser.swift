import Foundation

/// Turns bytes into an `HTTPRequest`, however they arrive.
///
/// A socket delivers a byte *stream*, not messages: one request can come in many reads, split anywhere, even in the
/// middle of the `\r\n\r\n` that ends the headers. So the parser is fed each chunk as it arrives and answers
/// "need more", "complete" or "invalid". Shape of a request:
/// ```
/// PUT /v1/rules/com.apple.Music HTTP/1.1\r\n      ← request line: method, target, version
/// Host: localhost\r\n                             ← header fields, one per line
/// Content-Type: application/json\r\n
/// Content-Length: 20\r\n
/// \r\n                                           ← blank line: end of the head
/// {"deviceUID":"abc"}                            ← body: exactly Content-Length bytes
/// ```
///
/// Deliberately strict, since our only client is our own Raycast extension: a body is sized by `Content-Length`
/// only (`Transfer-Encoding` is refused; Node sends small JSON bodies with a length), and sizes are capped so a
/// misbehaving client can't make us buffer without end.
struct HTTPRequestParser {
    enum Result: Equatable {
        case needMore
        case complete(HTTPRequest)
        /// Answer with this status and close. `reason` is for the log and the error body.
        case invalid(HTTPStatus, reason: String)
    }

    static let maxHeadBytes = 16 * 1024
    static let maxBodyBytes = 64 * 1024

    private var buffer = Data()
    private var head: Head?
    private var finished: Result?

    /// Adds the next chunk and reports where parsing stands. Once complete or invalid, further input is ignored and
    /// the same result is returned (one request per connection).
    mutating func append(_ chunk: Data) -> Result {
        if let finished { return finished }
        buffer.append(chunk)
        let result = parse()
        if result != .needMore { finished = result }
        return result
    }

    // MARK: - Private

    private struct Head {
        let method: String
        let path: String
        let pathSegments: [String]
        let query: [String: String]
        let headers: HTTPHeaders
        let contentLength: Int
    }

    private static let endOfHead = Data("\r\n\r\n".utf8)

    private mutating func parse() -> Result {
        if head == nil {
            guard let end = buffer.firstRange(of: Self.endOfHead) else {
                return buffer.count > Self.maxHeadBytes
                    ? .invalid(.headersTooLarge, reason: "request head over \(Self.maxHeadBytes) bytes")
                    : .needMore
            }
            let headBytes = buffer[buffer.startIndex..<end.lowerBound]
            guard headBytes.count <= Self.maxHeadBytes else {
                return .invalid(.headersTooLarge, reason: "request head over \(Self.maxHeadBytes) bytes")
            }
            switch Self.parseHead(headBytes) {
            case .success(let parsed): head = parsed
            case .failure(let error): return .invalid(error.status, reason: error.reason)
            }
            // Keep only what follows the head (the start of the body). `Data(...)` re-bases indices at 0.
            buffer = Data(buffer[end.upperBound...])
        }

        guard let head else { return .needMore }
        guard buffer.count >= head.contentLength else { return .needMore }
        return .complete(HTTPRequest(
            method: head.method,
            path: head.path,
            pathSegments: head.pathSegments,
            query: head.query,
            headers: head.headers,
            body: Data(buffer.prefix(head.contentLength))  // anything after it is ignored: one request per connection
        ))
    }

    private struct ParseError: Error {
        let status: HTTPStatus
        let reason: String
        // Two inits, not one with `status: HTTPStatus = .badRequest` first: Swift doesn't skip a defaulted
        // *unlabeled* leading parameter, so `ParseError("text")` would try to pass the text as the status.
        init(_ reason: String) {
            self.init(.badRequest, reason)
        }

        init(_ status: HTTPStatus, _ reason: String) {
            self.status = status
            self.reason = reason
        }
    }

    private static func parseHead(_ bytes: Data) -> Swift.Result<Head, ParseError> {
        guard let text = String(data: bytes, encoding: .utf8) else {
            return .failure(ParseError("request head is not valid UTF-8"))
        }
        // In Swift "\r\n" is a *single* Character (one grapheme cluster), so splitting on it splits on CRLF exactly.
        // The blank line that ends the head was already cut off, so an empty piece here means a malformed request.
        var lines = text.split(separator: "\r\n", omittingEmptySubsequences: false)[...]
        guard let requestLine = lines.popFirst() else { return .failure(ParseError("empty request")) }

        // Request line: exactly three parts separated by single spaces.
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return .failure(ParseError("malformed request line")) }
        let (method, target, version) = (String(parts[0]), String(parts[1]), String(parts[2]))

        guard !method.isEmpty, method.allSatisfy({ $0.isASCII && $0.isUppercase }) else {
            return .failure(ParseError("malformed method"))
        }
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return .failure(ParseError(.versionNotSupported, "unsupported version \(version)"))
        }
        guard target.hasPrefix("/") else { return .failure(ParseError("target must be an absolute path")) }

        // Target: path, then an optional query after "?".
        let pathAndQuery = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(pathAndQuery[0])
        var segments: [String] = []
        for rawSegment in path.split(separator: "/") {
            guard let decoded = rawSegment.removingPercentEncoding else {
                return .failure(ParseError("bad percent-encoding in path"))
            }
            segments.append(decoded)
        }
        var query: [String: String] = [:]
        if pathAndQuery.count == 2 {
            for pair in pathAndQuery[1].split(separator: "&") {
                let keyValue = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard let key = keyValue[0].removingPercentEncoding,
                      let value = (keyValue.count == 2 ? keyValue[1] : "").removingPercentEncoding
                else { return .failure(ParseError("bad percent-encoding in query")) }
                query[key] = value
            }
        }

        // Header fields: "Name: value". No spaces in the name; surrounding whitespace in the value is dropped.
        var headers = HTTPHeaders()
        for line in lines {
            if line.first == " " || line.first == "\t" {
                return .failure(ParseError("folded header lines are not supported"))
            }
            guard let colon = line.firstIndex(of: ":") else { return .failure(ParseError("malformed header line")) }
            let name = line[..<colon]
            guard !name.isEmpty, !name.contains(where: { $0 == " " || $0 == "\t" }) else {
                return .failure(ParseError("malformed header name"))
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if name.lowercased() == "content-length", let previous = headers[String(name)], previous != value {
                return .failure(ParseError("conflicting Content-Length headers"))
            }
            headers[String(name)] = value
        }

        if headers["Transfer-Encoding"] != nil {
            return .failure(ParseError(.notImplemented, "Transfer-Encoding is not supported; send Content-Length"))
        }
        var contentLength = 0
        if let lengthText = headers["Content-Length"] {
            guard !lengthText.isEmpty, lengthText.allSatisfy(\.isASCIIDigit), let length = Int(lengthText) else {
                return .failure(ParseError("invalid Content-Length"))
            }
            guard length <= maxBodyBytes else {
                return .failure(ParseError(.contentTooLarge, "body over \(maxBodyBytes) bytes"))
            }
            contentLength = length
        }

        return .success(Head(method: method, path: path, pathSegments: segments, query: query,
                             headers: headers, contentLength: contentLength))
    }
}

private extension Character {
    /// Only 0–9. (`isNumber` would also accept "²" or Arabic-Indic digits, and `Int("+5")` would accept a sign.)
    var isASCIIDigit: Bool { isASCII && isNumber }
}
