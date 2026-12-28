import AppKit
import Foundation
import Synchronization
import Testing
@testable import Arlowe

/// The host's side of the socket API: reading the event stream, and `HostBridge` against a real `SocketServer` on a
/// temporary socket, with a fake browser API behind it (no AppModel, no browser, no extension).
struct ServerSentEventParserTests {
    @Test func eventsAcrossChunkBoundariesAndCommentsSkipped() {
        var parser = ServerSentEventParser()
        let stream = "event: connected\ndata: {\"id\":\"a\"}\n\n: keep-alive\n\nevent: command\ndata: {\"tabId\":1}\n\n"
        var events: [ServerSentEventParser.Event] = []
        for byte in Data(stream.utf8) { events += parser.append(Data([byte])) }  // the worst case: byte by byte
        #expect(events == [.init(name: "connected", data: #"{"id":"a"}"#), .init(name: "command", data: #"{"tabId":1}"#)])
    }

    @Test func crlfLinesUnnamedEventsAndMultiLineData() {
        var parser = ServerSentEventParser()
        let events = parser.append(Data("data: one\r\ndata: two\r\n\r\nevent: empty\n\n".utf8))
        #expect(events == [.init(name: "message", data: "one\ntwo")])  // an event without data isn't dispatched
    }

    @Test func multiByteCharacterSplitAcrossChunks() {
        var parser = ServerSentEventParser()
        let bytes = Array("event: command\ndata: {\"title\":\"Café\"}\n\n".utf8)
        let split = bytes.firstIndex(of: 0xC3)! + 1  // inside "é"
        #expect(parser.append(Data(bytes[..<split])).isEmpty)
        #expect(parser.append(Data(bytes[split...])) == [.init(name: "command", data: #"{"title":"Café"}"#)])
    }
}

struct HostBridgeMessageTests {
    private let configuration = HostBridge.Configuration(
        socketPath: "/x", id: "abc", browser: .init(bundleID: "com.google.Chrome", name: "Google Chrome & Co"))

    @Test func streamRequestNamesTheBrowserPercentEncoded() {
        let request = HostBridge.streamRequest(configuration)
        #expect(request.hasPrefix("GET /v1/browsers/abc/commands?bundleID=com.google.Chrome&name=Google%20Chrome%20%26%20Co HTTP/1.1\r\n"))
        #expect(request.hasSuffix("\r\n\r\n"))
        let unknown = HostBridge.streamRequest(.init(socketPath: "/x", id: "abc", browser: .init()))
        #expect(unknown.hasPrefix("GET /v1/browsers/abc/commands HTTP/1.1\r\n"))
    }

    @Test func commandsBecomeExtensionMessages() throws {
        let message = try #require(HostBridge.extensionMessage(from: #"{"command":"seek","position":60,"tabId":12}"#,
                                                              type: "command"))
        let object = try #require(try JSONSerialization.jsonObject(with: message) as? [String: Any])
        #expect(object["type"] as? String == "command")
        #expect(object["command"] as? String == "seek")
        #expect(object["position"] as? Double == 60)
        #expect(object["tabId"] as? Int == 12)
        #expect(HostBridge.extensionMessage(from: "not json", type: "command") == nil)
    }

    @Test func statusMessage() {
        #expect(String(decoding: HostBridge.statusMessage(connected: true), as: UTF8.self) == #"{"connected":true,"type":"status"}"#)
    }

    @Test func statusCodeOfAResponseHead() {
        #expect(UnixSocket.statusCode(in: Data("HTTP/1.1 204 No Content\r\n".utf8)) == 204)
        #expect(UnixSocket.statusCode(in: Data("HTTP/1.1 409 Conf".utf8)) == nil)  // the line isn't whole yet
        #expect(UnixSocket.statusCode(in: Data("garbage\r\n".utf8)) == nil)
    }
}

/// A browser API that records what the host does: the stream requests it opens and the sessions it PUTs.
@MainActor
private final class FakeBrowserAPI {
    var streamRequests: [HTTPRequest] = []
    var puts: [Data] = []
    var artworkPuts: [Data] = []
    var stream: AsyncStream<String>.Continuation?

    func handle(_ request: HTTPRequest) -> HTTPResponse {
        switch request.method {
        case "GET":
            streamRequests.append(request)
            let (events, continuation) = AsyncStream.makeStream(of: String.self)
            stream = continuation
            continuation.yield(HTTPResponse.event("connected", data: #"{"id":"test"}"#))
            return .eventStream(events)
        case "PUT" where request.pathSegments.last == "artwork":
            artworkPuts.append(request.body)
            return HTTPResponse(status: .noContent)
        case "PUT":
            puts.append(request.body)
            return HTTPResponse(status: .noContent)
        default:
            return .error(.notFound, code: "not_found", message: "")
        }
    }
}

/// What the bridge sent to the extension, collected from its threads.
private final class ExtensionInbox: Sendable {
    private let messages = Mutex<[String]>([])
    func add(_ data: Data) { messages.withLock { $0.append(String(decoding: data, as: UTF8.self)) } }
    var all: [String] { messages.withLock { $0 } }
}

@MainActor
struct HostBridgeTests {
    let socketURL = FileManager.default.temporaryDirectory.appending(path: "ar-\(UUID().uuidString.prefix(8)).sock")
    private let api = FakeBrowserAPI()
    private let inbox = ExtensionInbox()

    private func makeServer() -> SocketServer {
        SocketServer(socketURL: socketURL) { [api] request in api.handle(request) }
    }

    private func makeBridge() -> HostBridge {
        HostBridge(.init(socketPath: socketURL.path, id: "test", browser: .init(bundleID: "com.google.Chrome", name: "Google Chrome"),
                         retryDelay: 0.1)) { [inbox] in inbox.add($0) }
    }

    private let sessions = Data(#"{"sessions":[{"state":"playing","tabId":1,"title":"Song"}]}"#.utf8)

    @Test func connectsSaysSoAndSendsTheSessions() async throws {
        let server = makeServer()
        try await server.start()
        let bridge = makeBridge()
        defer { bridge.stop(); server.stop() }

        bridge.submit(sessionsBody: sessions)  // before connecting: kept, sent once connected
        bridge.start()
        #expect(await waitUntil { inbox.all.contains(#"{"connected":true,"type":"status"}"#) })
        #expect(await waitUntil { api.puts == [sessions] })
        let request = try #require(api.streamRequests.first)
        #expect(request.pathSegments == ["v1", "browsers", "test", "commands"])
        #expect(request.query == ["bundleID": "com.google.Chrome", "name": "Google Chrome"])

        let newer = Data(#"{"sessions":[]}"#.utf8)
        bridge.submit(sessionsBody: newer)
        #expect(await waitUntil { api.puts.last == newer })
    }

    @Test func commandsFromTheStreamReachTheExtension() async throws {
        let server = makeServer()
        try await server.start()
        let bridge = makeBridge()
        defer { bridge.stop(); server.stop() }
        bridge.start()
        #expect(await waitUntil { api.stream != nil && bridge.isConnected })

        api.stream?.yield(HTTPResponse.event("command", data: #"{"command":"next","tabId":3}"#))
        #expect(await waitUntil { inbox.all.contains(#"{"command":"next","tabId":3,"type":"command"}"#) })
    }

    @Test func artworkRequestsAndRepliesUseTheBrowserConnection() async throws {
        let server = makeServer()
        try await server.start()
        let bridge = makeBridge()
        defer { bridge.stop(); server.stop() }
        bridge.start()
        #expect(await waitUntil { api.stream != nil && bridge.isConnected })

        let request = #"{"requestId":"A0000000-0000-4000-8000-000000000001","tabId":3}"#
        api.stream?.yield(HTTPResponse.event("artwork-request", data: request))
        #expect(await waitUntil {
            inbox.all.contains(#"{"requestId":"A0000000-0000-4000-8000-000000000001","tabId":3,"type":"artwork-request"}"#)
        })

        let reply = Data(#"{"type":"artwork","requestId":"A0000000-0000-4000-8000-000000000001","data":null}"#.utf8)
        guard case .artwork(let body) = NativeHost.parse(reply) else {
            Issue.record("expected an artwork reply")
            return
        }
        bridge.submit(artworkBody: body)
        #expect(await waitUntil { api.artworkPuts == [reply] })
        #expect(api.puts.isEmpty)

        let largeImage = try coverFixture()
        #expect(largeImage.count > BrowserArtwork.maxImageBytes)
        #expect(largeImage.count <= BrowserArtwork.maxDownloadBytes)
        let largeReply = Data(#"{"type":"artwork","requestId":"A0000000-0000-4000-8000-000000000001","data":"\#(largeImage.base64EncodedString())"}"#.utf8)
        guard case .artwork(let largeBody) = NativeHost.parse(largeReply) else {
            Issue.record("expected the native host to accept a larger cover")
            return
        }
        bridge.submit(artworkBody: largeBody)
        #expect(await waitUntil { api.artworkPuts.count == 2 })

        let forwarded = try #require(api.artworkPuts.last)
        #expect(forwarded.count <= HTTPRequestParser.maxBodyBytes)
        let decoded = try JSONDecoder().decode(BrowserArtwork.Reply.self, from: forwarded)
        #expect(decoded.requestId.uuidString == "A0000000-0000-4000-8000-000000000001")
        let data = try #require(decoded.data)
        #expect(data.count <= BrowserArtwork.maxImageBytes)
        let rep = try #require(NSBitmapImageRep(data: data))
        #expect(max(rep.pixelsWide, rep.pixelsHigh) <= 192)
    }

    private func coverFixture() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
                                                   bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false,
                                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        let pixels = try #require(bitmap.bitmapData)
        // A detailed image keeps the PNG larger than the local relay limit.
        var value: UInt32 = 1
        for index in 0..<bitmap.bytesPerPlane {
            value = (value &* 1_664_525) &+ 1_013_904_223
            pixels[index] = UInt8(truncatingIfNeeded: value >> 24)
        }
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test func reconnectsAfterArloweRestartsAndResendsTheSessions() async throws {
        let first = makeServer()
        try await first.start()
        let bridge = makeBridge()
        defer { bridge.stop() }
        bridge.submit(sessionsBody: sessions)
        bridge.start()
        #expect(await waitUntil { api.puts.count == 1 })

        first.stop()  // Arlowe quits
        #expect(await waitUntil { inbox.all.last == #"{"connected":false,"type":"status"}"# })

        let second = makeServer()  // …and starts again, on the same socket
        try await second.start()
        defer { second.stop() }
        #expect(await waitUntil(timeout: .seconds(3)) { api.streamRequests.count == 2 && api.puts.count == 2 })
        #expect(api.puts.last == sessions)
        #expect(inbox.all.last == #"{"connected":true,"type":"status"}"#)
    }

    @Test func keepsRetryingWhileArloweIsntRunning() async throws {
        let bridge = makeBridge()
        defer { bridge.stop() }
        bridge.start()
        try await Task.sleep(for: .milliseconds(350))  // a few retries against nothing
        #expect(!bridge.isConnected)
        #expect(inbox.all.isEmpty)  // never connected, so no status change to report

        let server = makeServer()
        try await server.start()
        defer { server.stop() }
        #expect(await waitUntil { bridge.isConnected })
    }
}
