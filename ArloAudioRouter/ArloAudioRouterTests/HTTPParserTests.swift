import Foundation
import Testing
@testable import ArloAudioRouter

private func parse(_ text: String) -> HTTPRequestParser.Result {
    var parser = HTTPRequestParser()
    return parser.append(Data(text.utf8))
}

private func request(_ result: HTTPRequestParser.Result) throws -> HTTPRequest {
    guard case .complete(let request) = result else {
        Issue.record("expected a complete request, got \(result)")
        throw CancellationError()
    }
    return request
}

private func status(_ result: HTTPRequestParser.Result) -> Int? {
    if case .invalid(let status, _) = result { return status.code }
    return nil
}

struct HTTPRequestParserTests {
    @Test func parsesAGet() throws {
        let get = try request(parse("GET /v1/state HTTP/1.1\r\nHost: localhost\r\nAccept: */*\r\n\r\n"))
        #expect(get.method == "GET")
        #expect(get.path == "/v1/state")
        #expect(get.pathSegments == ["v1", "state"])
        #expect(get.headers["host"] == "localhost")    // names are case-insensitive
        #expect(get.body.isEmpty)
    }

    @Test func parsesAPutWithAJSONBody() throws {
        let body = #"{"deviceUID":"BuiltInSpeakerDevice"}"#
        let put = try request(parse(
            "PUT /v1/rules/com.apple.Music HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        ))
        #expect(put.method == "PUT")
        #expect(put.pathSegments == ["v1", "rules", "com.apple.Music"])
        #expect(String(decoding: put.body, as: UTF8.self) == body)
    }

    @Test func decodesPercentEncodedSegmentsAndQuery() throws {
        let get = try request(parse("GET /v1/rules/com.example%2Fodd%20app?verbose=1&x=a%26b HTTP/1.1\r\n\r\n"))
        #expect(get.pathSegments == ["v1", "rules", "com.example/odd app"])
        #expect(get.query == ["verbose": "1", "x": "a&b"])
    }

    /// The point of an incremental parser: every possible split of the bytes gives the same request.
    @Test func everySplitPointGivesTheSameRequest() throws {
        let text = "PUT /v1/rules/a HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello"
        let bytes = Data(text.utf8)
        let whole = try request(parse(text))

        for split in 1..<bytes.count {
            var parser = HTTPRequestParser()
            #expect(parser.append(bytes.prefix(split)) == .needMore, "split at \(split)")
            #expect(parser.append(bytes.dropFirst(split)) == .complete(whole), "split at \(split)")
        }
    }

    @Test func byteByByteWorksToo() throws {
        let bytes = Data("PUT /x HTTP/1.1\r\nContent-Length: 2\r\n\r\nok".utf8)
        var parser = HTTPRequestParser()
        var result = HTTPRequestParser.Result.needMore
        for byte in bytes { result = parser.append(Data([byte])) }
        #expect(try request(result).body == Data("ok".utf8))
    }

    @Test func waitsForTheWholeBody() {
        var parser = HTTPRequestParser()
        #expect(parser.append(Data("PUT /x HTTP/1.1\r\nContent-Length: 10\r\n\r\nhalf".utf8)) == .needMore)
    }

    @Test func ignoresBytesAfterTheBodyAndInputAfterCompletion() throws {
        var parser = HTTPRequestParser()
        let first = try request(parser.append(Data("PUT /x HTTP/1.1\r\nContent-Length: 2\r\n\r\nokEXTRA".utf8)))
        #expect(first.body == Data("ok".utf8))
        #expect(parser.append(Data("GET /y HTTP/1.1\r\n\r\n".utf8)) == .complete(first))
    }

    @Test func http10IsAccepted() throws {
        #expect(try request(parse("GET / HTTP/1.0\r\n\r\n")).pathSegments.isEmpty)
    }

    @Test(arguments: [
        ("GET /v1/state\r\n\r\n", 400),                                 // two-part request line
        ("GET  /v1/state HTTP/1.1\r\n\r\n", 400),                        // double space
        ("get /v1/state HTTP/1.1\r\n\r\n", 400),                         // methods are case-sensitive
        ("GET v1/state HTTP/1.1\r\n\r\n", 400),                          // not an absolute path
        ("GET / HTTP/2.0\r\n\r\n", 505),
        ("GET / HTTP/1.1\r\nNoColonHere\r\n\r\n", 400),
        ("GET / HTTP/1.1\r\nBad Name: x\r\n\r\n", 400),
        ("GET / HTTP/1.1\r\nA: 1\r\n folded\r\n\r\n", 400),
        ("PUT / HTTP/1.1\r\nContent-Length: abc\r\n\r\n", 400),
        ("PUT / HTTP/1.1\r\nContent-Length: -1\r\n\r\n", 400),
        ("PUT / HTTP/1.1\r\nContent-Length: +5\r\n\r\n", 400),
        ("PUT / HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 3\r\n\r\nok", 400),
        ("PUT / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n", 501),
        ("PUT / HTTP/1.1\r\nContent-Length: 999999\r\n\r\n", 413),
        ("GET /bad%zz HTTP/1.1\r\n\r\n", 400),
    ])
    func rejectsMalformedRequests(text: String, expected: Int) {
        #expect(status(parse(text)) == expected)
    }

    @Test func rejectsAnOversizedHeadEvenWithoutItsEnd() {
        let endless = "GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: HTTPRequestParser.maxHeadBytes)
        #expect(status(parse(endless)) == 431)
    }
}

struct HTTPResponseTests {
    @Test func serializesExactBytes() throws {
        let response = try HTTPResponse.json(["ok": true])
        #expect(String(decoding: response.serialized(), as: UTF8.self) ==
            "HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}")
    }

    @Test func emptyResponseHasZeroLength() {
        #expect(String(decoding: HTTPResponse(status: .noContent).serialized(), as: UTF8.self) ==
            "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    }

    @Test func jsonKeysAreSortedAndSlashesKept() throws {
        let response = try HTTPResponse.json(["b": "x/y", "a": "1"])
        #expect(String(decoding: response.body, as: UTF8.self) == #"{"a":"1","b":"x/y"}"#)
    }
}
