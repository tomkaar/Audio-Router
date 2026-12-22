import Darwin
import Foundation
import Synchronization
import Testing
@testable import ArloAudioRouter

/// Minimal blocking client: connect, write the given chunks, read until the server closes. Runs on a background
/// thread (`Task.detached`): the server answers on the main queue, so a blocking read on the main actor would wait
/// for itself forever.
enum UnixSocketClient {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func exchange(path: String, chunks: [Data], pauseBetweenChunks: Duration = .zero) async throws -> String {
        try await Task.detached {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw Failure(description: "socket() failed") }
            defer { close(fd) }

            var timeout = timeval(tv_sec: 3, tv_usec: 0)  // never hang a test run
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix(103)) }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard connected == 0 else { throw Failure(description: "connect() failed: errno \(errno)") }

            for (index, chunk) in chunks.enumerated() {
                if index > 0 { try await Task.sleep(for: pauseBetweenChunks) }
                _ = chunk.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            }

            var response = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fd, &buffer, buffer.count)
                if count <= 0 { break }  // 0 = server closed (Connection: close), <0 = timeout/error
                response.append(contentsOf: buffer[0..<count])
            }
            return String(decoding: response, as: UTF8.self)
        }.value
    }

    /// Sends `request`, reads until the response contains `marker`, then hangs up. For streams, which don't end.
    static func readStream(_ request: String, from path: String, until marker: String) async throws -> String {
        try await Task.detached {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw Failure(description: "socket() failed") }
            defer { close(fd) }
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix(103)) }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard connected == 0 else { throw Failure(description: "connect() failed: errno \(errno)") }
            _ = request.withCString { write(fd, $0, strlen($0)) }

            var response = ""
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !response.contains(marker) {
                let count = read(fd, &buffer, buffer.count)
                if count <= 0 { throw Failure(description: "closed or timed out before \(marker.debugDescription); got \(response.debugDescription)") }
                response += String(decoding: buffer[0..<count], as: UTF8.self)
            }
            return response
        }.value
    }

    static func send(_ text: String, to path: String) async throws -> String {
        try await exchange(path: path, chunks: [Data(text.utf8)])
    }
}

@MainActor
struct SocketServerTests {
    /// Short path: Unix socket paths are limited to 103 bytes.
    let socketURL = FileManager.default.temporaryDirectory.appending(path: "ar-\(UUID().uuidString.prefix(8)).sock")

    /// The stream `GET /v1/events` answers with; set by a test before the request.
    private let events = EventsBox()

    private func makeServer(timeout: Duration = .seconds(5), keepAlive: Duration = .seconds(15)) -> SocketServer {
        SocketServer(socketURL: socketURL, requestTimeout: timeout, keepAliveInterval: keepAlive) { [events] request in
            if request.pathSegments == ["v1", "events"], let stream = events.stream {
                return .eventStream(stream)
            }
            if request.method == "GET", request.pathSegments == ["v1", "ping"] {
                return (try? .json(["ok": true])) ?? HTTPResponse(status: .internalServerError)
            }
            if request.method == "PUT" {
                return HTTPResponse(status: .ok, body: request.body)  // echo, to check bodies arrive whole
            }
            return .error(.notFound, code: "not_found", message: "no route")
        }
    }

    // MARK: Event streams

    @Test func anEventStreamSendsAHeadWithoutLengthThenEachEventThenCloses() async throws {
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        events.stream = stream
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        continuation.yield(HTTPResponse.event("state", data: #"{"n":1}"#))
        continuation.yield(HTTPResponse.event("state", data: #"{"n":2}"#))
        continuation.finish()
        let response = try await UnixSocketClient.send("GET /v1/events HTTP/1.1\r\n\r\n", to: socketURL.path)
        #expect(response.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(response.contains("Content-Type: text/event-stream; charset=utf-8\r\n"))
        #expect(!response.contains("Content-Length"))
        #expect(response.hasSuffix("\r\n\r\nevent: state\ndata: {\"n\":1}\n\nevent: state\ndata: {\"n\":2}\n\n"))
    }

    @Test func aClientHangingUpCancelsTheStream() async throws {
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        let ended = Flag()
        continuation.onTermination = { _ in ended.set() }
        events.stream = stream
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        continuation.yield(HTTPResponse.event("state", data: "{}"))
        _ = try await UnixSocketClient.readStream("GET /v1/events HTTP/1.1\r\n\r\n", from: socketURL.path, until: "data: {}")
        // The client has closed its socket; the server notices and cancels the stream.
        try await waitUntil { ended.isSet }
    }

    @Test func aQuietStreamGetsKeepAliveComments() async throws {
        let (stream, _) = AsyncStream.makeStream(of: String.self)
        events.stream = stream
        let server = makeServer(keepAlive: .milliseconds(50))
        try await server.start()
        defer { server.stop() }

        let response = try await UnixSocketClient.readStream("GET /v1/events HTTP/1.1\r\n\r\n", from: socketURL.path, until: ": keep-alive\n\n")
        #expect(response.contains("text/event-stream"))
    }

    @Test func answersAGet() async throws {
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        let response = try await UnixSocketClient.send("GET /v1/ping HTTP/1.1\r\nHost: localhost\r\n\r\n", to: socketURL.path)
        #expect(response.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(response.hasSuffix("\r\n\r\n{\"ok\":true}"))
    }

    @Test func aBodySentInPiecesArrivesWhole() async throws {
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        let head = "PUT /v1/rules/x HTTP/1.1\r\nContent-Length: 11\r\n\r\nhello"
        let response = try await UnixSocketClient.exchange(
            path: socketURL.path, chunks: [Data(head.utf8), Data(" world".utf8)], pauseBetweenChunks: .milliseconds(50)
        )
        #expect(response.hasSuffix("\r\n\r\nhello world"))
    }

    @Test func malformedRequestGetsA400WithTheErrorEnvelope() async throws {
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        let response = try await UnixSocketClient.send("NOT HTTP\r\n\r\n", to: socketURL.path)
        #expect(response.hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
        #expect(response.contains(#""code":"bad_request""#))
    }

    @Test func unknownRoutesAreTheHandlersBusiness() async throws {
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        let response = try await UnixSocketClient.send("GET /nope HTTP/1.1\r\n\r\n", to: socketURL.path)
        #expect(response.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
    }

    @Test func aClientThatStallsGetsA408() async throws {
        let server = makeServer(timeout: .milliseconds(200))
        try await server.start()
        defer { server.stop() }

        let response = try await UnixSocketClient.send("GET /v1/ping HTTP/1.1\r\n", to: socketURL.path)  // never ends
        #expect(response.hasPrefix("HTTP/1.1 408 Request Timeout\r\n"))
    }

    @Test func socketIsPrivateToThisUser() async throws {
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        let attributes = try FileManager.default.attributesOfItem(atPath: socketURL.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
    }

    @Test func aStaleSocketFileIsReplaced() async throws {
        // Left behind by a crash: a file at the path, nobody listening.
        FileManager.default.createFile(atPath: socketURL.path, contents: Data())
        let server = makeServer()
        try await server.start()
        defer { server.stop() }

        let response = try await UnixSocketClient.send("GET /v1/ping HTTP/1.1\r\n\r\n", to: socketURL.path)
        #expect(response.hasPrefix("HTTP/1.1 200"))
    }

    @Test func aSecondInstanceDoesNotStealTheSocket() async throws {
        let first = makeServer()
        try await first.start()
        defer { first.stop() }

        await #expect(throws: SocketServer.StartError.anotherInstanceRunning(socketURL.path)) {
            try await makeServer().start()
        }
        // The first one still answers.
        let response = try await UnixSocketClient.send("GET /v1/ping HTTP/1.1\r\n\r\n", to: socketURL.path)
        #expect(response.hasPrefix("HTTP/1.1 200"))
    }

    @Test func stopRemovesTheSocketFile() async throws {
        let server = makeServer()
        try await server.start()
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: socketURL.path))
        #expect(!server.isListening)
    }

    @Test func rejectsAPathTooLongForAUnixSocket() async {
        let long = URL(filePath: "/tmp/" + String(repeating: "x", count: 120))
        await #expect(throws: SocketServer.StartError.pathTooLong(long.path)) {
            try await SocketServer(socketURL: long) { _ in HTTPResponse(status: .ok) }.start()
        }
    }
}

/// Holds the stream a test wants `GET /v1/events` to answer with (the server's handler is built before the test sets it).
@MainActor
final class EventsBox {
    var stream: AsyncStream<String>?
}

/// A thread-safe one-way switch, for callbacks that run off the main actor.
final class Flag: Sendable {
    private let value = Mutex(false)
    var isSet: Bool { value.withLock { $0 } }
    func set() { value.withLock { $0 = true } }
}
