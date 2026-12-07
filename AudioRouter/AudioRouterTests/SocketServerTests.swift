import Darwin
import Foundation
import Testing
@testable import AudioRouter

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

    static func send(_ text: String, to path: String) async throws -> String {
        try await exchange(path: path, chunks: [Data(text.utf8)])
    }
}

@MainActor
struct SocketServerTests {
    /// Short path: Unix socket paths are limited to 103 bytes.
    let socketURL = FileManager.default.temporaryDirectory.appending(path: "ar-\(UUID().uuidString.prefix(8)).sock")

    private func makeServer(timeout: Duration = .seconds(5)) -> SocketServer {
        SocketServer(socketURL: socketURL, requestTimeout: timeout) { request in
            if request.method == "GET", request.pathSegments == ["v1", "ping"] {
                return (try? .json(["ok": true])) ?? HTTPResponse(status: .internalServerError)
            }
            if request.method == "PUT" {
                return HTTPResponse(status: .ok, body: request.body)  // echo, to check bodies arrive whole
            }
            return .error(.notFound, code: "not_found", message: "no route")
        }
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
