import Darwin
import Foundation

/// Plain blocking BSD sockets to a Unix domain socket: the client side, for the browser extension's host
/// (HostBridge.swift), the API client (APIClient.swift) and the server's own "is someone already listening?" check.
///
/// Blocking on purpose: the host runs a few threads that each do one thing (hold the commands stream, send a
/// request), and a blocking read with a timeout is the simplest way to say that. Never call these on the main actor
/// of the app: the server answers on the main queue, so a blocking read there would wait for itself.
enum UnixSocket {
    struct Failure: Error, Equatable, CustomStringConvertible {
        let description: String
        /// The `errno` of a failed `connect()`, so callers can tell "nobody is serving this path" (`ENOENT`: no
        /// socket file; `ECONNREFUSED`: a stale file left by a crash) from other failures. nil for everything else.
        var errorCode: Int32? = nil
    }

    /// A connected socket. `receiveTimeout`: a read that waits longer fails (nil: wait forever).
    static func connect(path: String, receiveTimeout: TimeInterval? = nil) throws(Failure) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure(description: "socket() failed: errno \(errno)") }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            close(fd)
            throw Failure(description: "socket path too long: \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8.prefix(capacity - 1))  // the rest stays zero: NUL-terminated
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(fd)
            throw Failure(description: "connect() failed: \(String(cString: strerror(code)))", errorCode: code)
        }
        // A write to a socket whose other end has gone returns an error instead of killing the process (SIGPIPE).
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        if let receiveTimeout {
            var timeout = timeval(tv_sec: Int(receiveTimeout), tv_usec: Int32((receiveTimeout.truncatingRemainder(dividingBy: 1)) * 1_000_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        }
        return fd
    }

    static func writeAll(_ fd: Int32, _ data: Data) throws(Failure) {
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { write(fd, $0.baseAddress! + offset, $0.count - offset) }
            guard written > 0 else { throw Failure(description: "write() failed: errno \(errno)") }
            offset += written
        }
    }

    /// The next bytes; nil when the other end closed, the read timed out, or it failed.
    static func readSome(_ fd: Int32) -> Data? {
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let count = read(fd, &buffer, buffer.count)
        guard count > 0 else { return nil }
        return Data(buffer[0..<count])
    }

    /// One HTTP request on its own connection (the server answers one per connection and closes). Returns the status
    /// code; the body isn't needed by any caller.
    static func request(_ method: String, _ target: String, body: Data? = nil, socketPath: String,
                        timeout: TimeInterval = 5) throws(Failure) -> Int {
        let fd = try connect(path: socketPath, receiveTimeout: timeout)
        defer { close(fd) }
        var head = "\(method) \(target) HTTP/1.1\r\nHost: localhost\r\n"
        if let body { head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n" }
        head += "\r\n"
        try writeAll(fd, Data(head.utf8) + (body ?? Data()))
        var response = Data()
        while let chunk = readSome(fd) {
            response.append(chunk)
            if let code = statusCode(in: response) { return code }
        }
        throw Failure(description: "no response to \(method) \(target)")
    }

    /// The status code of a response that starts with `HTTP/1.1 204 No Content\r\n`; nil until that line is whole.
    static func statusCode(in response: Data) -> Int? {
        guard let end = response.firstRange(of: Data("\r\n".utf8)) else { return nil }
        let line = String(decoding: response[response.startIndex..<end.lowerBound], as: UTF8.self)
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/") else { return nil }
        return Int(parts[1])
    }
}
