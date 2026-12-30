import Darwin
import Foundation
import Testing
@testable import Arlowe
@testable import ArloweContracts

/// The response reader on its own: bytes in, a response (or "not yet", or an error) out.
struct HTTPResponseReaderTests {
    private func reader(_ text: String) -> HTTPResponseReader {
        var reader = HTTPResponseReader()
        reader.append(Data(text.utf8))
        return reader
    }

    @Test func aResponseIsCompleteOnceContentLengthBytesArrived() throws {
        let response = try reader("HTTP/1.1 200 OK\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}")
            .response(closed: false)
        #expect(response == .init(status: 200, body: Data(#"{"ok":true}"#.utf8)))
    }

    @Test func aPartialBodyIsNotYetComplete() throws {
        #expect(try reader("HTTP/1.1 200 OK\r\nContent-Length: 11\r\n\r\n{\"ok\"").response(closed: false) == nil)
    }

    @Test func aPartialHeadIsNotYetComplete() throws {
        #expect(try reader("HTTP/1.1 200 OK\r\nContent-Len").response(closed: false) == nil)
    }

    @Test func chunksAddUp() throws {
        var reader = HTTPResponseReader()
        reader.append(Data("HTTP/1.1 204 No Content\r\nContent-".utf8))
        #expect(try reader.response(closed: false) == nil)
        reader.append(Data("Length: 0\r\n\r\n".utf8))
        #expect(try reader.response(closed: false) == .init(status: 204, body: Data()))
    }

    @Test func headerNamesAreCaseInsensitive() throws {
        let response = try reader("HTTP/1.1 200 OK\r\ncontent-length: 2\r\n\r\n{}").response(closed: false)
        #expect(response?.body == Data("{}".utf8))
    }

    @Test func bytesPastContentLengthAreNotPartOfTheBody() throws {
        let response = try reader("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}junk").response(closed: false)
        #expect(response?.body == Data("{}".utf8))
    }

    @Test func withoutContentLengthTheBodyRunsUntilClose() throws {
        let partial = reader("HTTP/1.1 200 OK\r\n\r\nhello")
        #expect(try partial.response(closed: false) == nil)
        #expect(try partial.response(closed: true) == .init(status: 200, body: Data("hello".utf8)))
    }

    @Test func aHangUpBeforeTheBodyIsCompleteIsAnError() {
        #expect(throws: HTTPResponseReader.Failure(description: "the answer was cut short: 3 of 11 bytes")) {
            try reader("HTTP/1.1 200 OK\r\nContent-Length: 11\r\n\r\n{\"o").response(closed: true)
        }
    }

    @Test func aHangUpWithoutAnyBytesIsNoAnswer() {
        #expect(throws: HTTPResponseReader.Failure(description: "no answer")) {
            try HTTPResponseReader().response(closed: true)
        }
    }

    @Test func somethingOtherThanHTTPIsAnError() {
        #expect(throws: HTTPResponseReader.Failure(description: "the answer isn't an HTTP response")) {
            try reader("SSH-2.0-OpenSSH\r\n\r\n").response(closed: false)
        }
    }
}

/// The pure helpers of the client.
struct APIClientHelperTests {
    @Test func pathSegmentsEncodeEverythingButUnreservedCharacters() {
        #expect(APIClient.pathSegment("com.spotify.client") == "com.spotify.client")
        #expect(APIClient.pathSegment("AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1")
            == "AppleUSBAudioEngine%3AApple%2C%20Inc.%3AEarPods%3AJX3QK72GHF%3A1")
        #expect(APIClient.pathSegment("a/b?c#d%e") == "a%2Fb%3Fc%23d%25e")
        #expect(APIClient.pathSegment("Café") == "Caf%C3%A9")  // non-ASCII letters too
    }

    @Test @MainActor func theSocketIsNextToSettingsJSONForServerAndClientAlike() {
        let expected = RulesStore.defaultFileURL.deletingLastPathComponent().appending(path: "ctl.sock")
        #expect(API.defaultSocketURL == expected)
        #expect(SocketServer.defaultSocketURL == expected)
        #expect(APIClient().socketPath == expected.path)
    }

    @Test func anErrorBodyBecomesTheAPIsCodeAndMessage() {
        let body = Data(#"{"error":{"code":"device_not_found","message":"No device nope"}}"#.utf8)
        #expect(APIClient.failure(for: .init(status: 404, body: body))
            == .api(status: 404, code: "device_not_found", message: "No device nope"))
    }

    @Test func anErrorWithoutTheEnvelopeStillBecomesAnAPIError() {
        #expect(APIClient.failure(for: .init(status: 502, body: Data("Bad Gateway".utf8)))
            == .api(status: 502, code: "http_502", message: "HTTP status 502"))
    }
}

/// The client against the real `SocketServer`, with a handler per test standing in for the routes.
@MainActor
struct APIClientTests {
    /// Short path: Unix socket paths are limited to 103 bytes.
    let socketURL = FileManager.default.temporaryDirectory.appending(path: "ac-\(UUID().uuidString.prefix(8)).sock")
    /// Every request the server got, in order.
    let received = ReceivedRequests()

    var client: APIClient { APIClient(socketPath: socketURL.path, timeout: 3) }

    private func startServer(_ handler: @escaping @MainActor (HTTPRequest) -> HTTPResponse) async throws -> SocketServer {
        let server = SocketServer(socketURL: socketURL) { [received] request in
            received.requests.append(request)
            return handler(request)
        }
        try await server.start()
        return server
    }

    /// Runs a blocking client call off the main actor: the server answers on the main actor, so a call made here would
    /// wait for itself.
    private func offMain<T: Sendable>(_ call: @escaping @Sendable () throws(APIClient.Failure) -> T) async
        -> Result<T, APIClient.Failure> {
        await Task.detached { Result { () throws(APIClient.Failure) -> T in try call() } }.value
    }

    struct Echo: Codable, Equatable, Sendable {
        let volume: Double
        let muted: Bool
    }

    @Test func getDecodesTheJSONAnswer() async throws {
        let server = try await startServer { _ in try! .json(Echo(volume: 0.5, muted: true)) }
        defer { server.stop() }

        let client = client
        let result = await offMain { () throws(APIClient.Failure) in try client.get("/v1/thing", as: Echo.self) }
        #expect(try result.get() == Echo(volume: 0.5, muted: true))
        #expect(received.requests.map(\.method) == ["GET"])
        #expect(received.requests.first?.path == "/v1/thing")
    }

    @Test func putSendsTheBodyAsJSONAndDecodesTheAnswer() async throws {
        let server = try await startServer { request in
            HTTPResponse(status: .ok, headers: [("Content-Type", "application/json")], body: request.body)  // echo
        }
        defer { server.stop() }

        let client = client
        let result = await offMain { () throws(APIClient.Failure) in
            try client.put("/v1/rules/com.spotify.client", body: Echo(volume: 0.25, muted: false), as: Echo.self)
        }
        #expect(try result.get() == Echo(volume: 0.25, muted: false))
        let request = try #require(received.requests.first)
        #expect(request.method == "PUT")
        #expect(request.headers["Content-Type"] == "application/json")
        #expect(String(decoding: request.body, as: UTF8.self) == #"{"muted":false,"volume":0.25}"#)
    }

    // MARK: Event streams (arlowe watch)

    /// Collects a stream's events off the main actor, stopping after `limit` if given.
    private func events(limit: Int? = nil) async -> Result<[ServerSentEventParser.Event], APIClient.Failure> {
        let client = client
        return await offMain { () throws(APIClient.Failure) in
            var events: [ServerSentEventParser.Event] = []
            try client.events("/v1/events") { event in
                events.append(event)
                return limit.map { events.count < $0 } ?? true
            }
            return events
        }
    }

    @Test func eventsArriveUntilTheStreamEnds() async throws {
        let server = try await startServer { _ in
            .eventStream(AsyncStream { continuation in
                continuation.yield("event: state\ndata: {\"n\":1}\n\n")
                continuation.yield(": keep-alive\n\n")
                continuation.yield("event: state\ndata: {\"n\":2}\n\n")
                continuation.finish()  // the app quits
            })
        }
        defer { server.stop() }

        #expect(try await events().get() == [.init(name: "state", data: #"{"n":1}"#), .init(name: "state", data: #"{"n":2}"#)])
        #expect(received.requests.first?.path == "/v1/events")
        #expect(received.requests.first?.headers["Accept"] == "text/event-stream")
    }

    @Test func eventsStopWhenTheCallerSaysSo() async throws {
        let server = try await startServer { _ in
            .eventStream(AsyncStream { continuation in
                continuation.yield("event: state\ndata: 1\n\n")  // and never finishes
            })
        }
        defer { server.stop() }
        #expect(try await events(limit: 1).get().map(\.data) == ["1"])
    }

    @Test func eventsReportAnErrorAnswer() async throws {
        let server = try await startServer { _ in try! .json(APIErrorBody(error: .init(code: "not_found", message: "No route")), status: .notFound) }
        defer { server.stop() }
        #expect(await events() == .failure(.api(status: 404, code: "not_found", message: "No route")))
    }

    @Test func eventsWithoutAnAppAreNotRunning() async {
        #expect(await events() == .failure(.notRunning))
    }

    @Test func deleteAcceptsNoContent() async throws {
        let server = try await startServer { _ in HTTPResponse(status: .noContent) }
        defer { server.stop() }

        let client = client
        let result = await offMain { () throws(APIClient.Failure) in try client.delete("/v1/rules/com.spotify.client") }
        #expect(throws: Never.self) { try result.get() }
        #expect(received.requests.map(\.method) == ["DELETE"])
    }

    @Test func anAPIErrorArrivesWithItsCodeAndMessage() async throws {
        let server = try await startServer { _ in
            .error(.notFound, code: "device_not_found", message: "No connected output device with UID nope")
        }
        defer { server.stop() }

        let client = client
        let result = await offMain { () throws(APIClient.Failure) in try client.put("/v1/devices/nope/volume", body: Echo(volume: 1, muted: false)) }
        #expect(throws: APIClient.Failure.api(status: 404, code: "device_not_found",
                                              message: "No connected output device with UID nope")) {
            try result.get()
        }
    }

    @Test func anEncodedSegmentArrivesDecoded() async throws {
        let server = try await startServer { _ in HTTPResponse(status: .noContent) }
        defer { server.stop() }

        let uid = "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1"
        let client = client
        _ = await offMain { () throws(APIClient.Failure) in
            try client.delete("/v1/hidden-devices/\(APIClient.pathSegment(uid))")
        }
        #expect(received.requests.first?.pathSegments == ["v1", "hidden-devices", uid])
    }

    @Test func aLargeAnswerArrivesWhole() async throws {
        // Far more than one read (16 KB): a /v1/state with many apps and browser tabs can be this big.
        let big = String(repeating: "x", count: 200_000)
        let server = try await startServer { _ in try! .json(["text": big]) }
        defer { server.stop() }

        let client = client
        let result = await offMain { () throws(APIClient.Failure) in try client.get("/v1/big", as: [String: String].self) }
        #expect(try result.get()["text"]?.count == 200_000)
    }

    @Test func anAnswerThatIsntTheExpectedJSONIsAnUnexpectedBody() async throws {
        let server = try await startServer { _ in try! .json(["ok": true]) }
        defer { server.stop() }

        let client = client
        let result = await offMain { () throws(APIClient.Failure) in try client.state() }
        guard case .failure(.unexpectedBody) = result else {
            Issue.record("expected .unexpectedBody, got \(result)")
            return
        }
    }

    @Test func noSocketFileMeansNotRunning() {
        // No server: connect() fails at once, so calling on the main actor is fine here.
        #expect(throws: APIClient.Failure.notRunning) { try client.state() }
    }

    @Test func aStaleSocketFileMeansNotRunning() throws {
        // What a crash leaves: a socket file nobody listens on. Bound, never listening, closed: connect() is refused.
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: socketURL.path.utf8.prefix(103)) }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(fd)
        try #require(bound == 0)
        defer { unlink(socketURL.path) }

        #expect(throws: APIClient.Failure.notRunning) { try client.state() }
    }
}

/// The requests a test server received. Main actor: the server's handler runs there, and so do the tests.
@MainActor
final class ReceivedRequests {
    var requests: [HTTPRequest] = []
}
