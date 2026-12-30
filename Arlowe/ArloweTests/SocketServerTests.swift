import ArloweContracts
import Darwin
import Foundation
import Synchronization
import Testing
@testable import Arlowe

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

    /// Opens a socket, sends `request`, reads until `marker`, and returns the open fd. Caller must `close()` it.
    /// For tests that need the client-side fd to stay alive while they poll the server.
    static func openStreaming(_ request: String, from path: String, until marker: String) async throws -> Int32 {
        try await Task.detached {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw Failure(description: "socket() failed") }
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
            guard connected == 0 else { close(fd); throw Failure(description: "connect() failed: errno \(errno)") }
            _ = request.withCString { write(fd, $0, strlen($0)) }
            var response = ""
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !response.contains(marker) {
                let count = read(fd, &buffer, buffer.count)
                if count <= 0 {
                    close(fd)
                    throw Failure(description: "closed or timed out before \(marker.debugDescription); got \(response.debugDescription)")
                }
                response += String(decoding: buffer[0..<count], as: UTF8.self)
            }
            return fd
        }.value
    }
}

@MainActor
struct SocketServerTests {
    /// Short path: Unix socket paths are limited to 103 bytes.
    let socketURL = FileManager.default.temporaryDirectory.appending(path: "ar-\(UUID().uuidString.prefix(8)).sock")

    /// The stream `GET /v1/events` answers with; set by a test before the request.
    private let events = EventsBox()

    private func makeServer(timeout: Duration = .seconds(5), keepAlive: Duration = .seconds(15),
                            maxConnections: Int = 32, maxStreamingPendingBytes: Int = 256 * 1024) -> SocketServer {
        SocketServer(socketURL: socketURL, requestTimeout: timeout, keepAliveInterval: keepAlive,
                     maxConnections: maxConnections,
                     maxStreamingPendingBytes: maxStreamingPendingBytes) { [events] request in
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

    /// A parent dir owned by us but wider than 0700 (a fresh install from before the private-dir guard inherits
    /// `Application Support`'s default 0755) must be tightened to 0700 by `start()`, not refused — refusing would
    /// strand every existing installation on a one-time chmod the user can't guess from the log line.
    @Test func tightensExistingParentDirectoryToOhSevenHundred() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "arlowe-perm-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = chmod(dir.path, 0o755)

        let socket = dir.appending(path: "ctl.sock")
        let server = SocketServer(socketURL: socket) { _ in HTTPResponse(status: .ok) }
        try await server.start()
        defer { server.stop() }

        var info = stat()
        #expect(lstat(dir.path, &info) == 0)
        #expect((info.st_mode & 0o777) == 0o700)
    }

    /// Over the connection cap: the extra connections are cancelled before the server reads any request, so the
    /// client sees an empty read / reset rather than an HTTP response.
    @Test func dropsNewConnectionsPastTheConcurrencyCap() async throws {
        let (stream, _) = AsyncStream.makeStream(of: String.self)
        events.stream = stream
        let server = makeServer(maxConnections: 2)  // tiny cap so we can hit it with two SSE streams
        try await server.start()
        defer { server.stop() }

        // Two long-lived SSE connections take the two slots. Hold the client-side fds open so the server's
        // connection count stays at 2 while we poke with a third attempt.
        let fd1 = try await UnixSocketClient.openStreaming("GET /v1/events HTTP/1.1\r\n\r\n", from: socketURL.path, until: "200 OK")
        let fd2 = try await UnixSocketClient.openStreaming("GET /v1/events HTTP/1.1\r\n\r\n", from: socketURL.path, until: "200 OK")
        defer { close(fd1); close(fd2) }
        try await waitUntil { server.connectionCount == 2 }

        // The third attempt lands, is cancelled by the server, and comes back empty.
        let response = try await UnixSocketClient.send("GET /v1/ping HTTP/1.1\r\n\r\n", to: socketURL.path)
        #expect(response.isEmpty, "Expected the cancelled connection to read empty, got: \(response.debugDescription)")
        #expect(server.connectionCount == 2)
    }

    /// Set the per-stream pending-write ceiling very low, push more than that at a client that has stopped reading,
    /// and watch the server drop the subscriber instead of letting the queue grow without bound.
    @Test func dropsSSESubscriberWhenPendingWritesCrossTheCeiling() async throws {
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        events.stream = stream
        let server = makeServer(maxStreamingPendingBytes: 2 * 1024)  // 2 KB ceiling for the test
        try await server.start()
        defer { server.stop() }

        // Open the SSE stream and HOLD the client-side fd open without further reads. The server's pending-write
        // queue grows as we push events and the kernel's send buffer fills.
        let fd = try await UnixSocketClient.openStreaming("GET /v1/events HTTP/1.1\r\n\r\n", from: socketURL.path, until: "200 OK")
        defer { close(fd) }
        try await waitUntil { server.connectionCount == 1 }

        // Push ~1 MB of events: well past both the kernel's SNDBUF and our 2 KB software ceiling. Once accounting
        // crosses the ceiling, the exchange is closed and connectionCount drops to 0.
        let kibEvent = HTTPResponse.event("state", data: String(repeating: "x", count: 1024))
        for _ in 0..<1024 { continuation.yield(kibEvent) }

        try await waitUntil { server.connectionCount == 0 }
    }

    /// Creating a fresh dir via `start()`: the directory must end up 0700 and the socket inside it must be 0600.
    @Test func createsTheParentDirectoryAs0700() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "arlowe-fresh-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: dir) }
        let socket = dir.appending(path: "ctl.sock")

        let server = SocketServer(socketURL: socket) { _ in HTTPResponse(status: .ok) }
        try await server.start()
        defer { server.stop() }

        var info = stat()
        #expect(lstat(dir.path, &info) == 0)
        #expect((info.st_mode & 0o777) == 0o700)
        #expect(info.st_uid == getuid())

        #expect(lstat(socket.path, &info) == 0)
        #expect((info.st_mode & 0o777) == 0o600)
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
