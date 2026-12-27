import Darwin
import Foundation

/// Fetches image bytes from a page-supplied URL while blocking the kinds of destinations a webpage shouldn't be
/// able to reach through Arlowe Audio Router: non-HTTPS targets, hostnames that always resolve to local scope,
/// IPs on private networks (loopback, link-local, RFC1918, CGNAT, ULA, multicast, unspecified), redirects, and
/// non-image responses. Centralized so the artwork path can't accidentally become an SSRF surface.
enum SafeImageFetcher {
    /// Response-body cap. Artwork over this is dropped unread — far larger than any legitimate cover
    /// (Spotify's biggest is ~640×640 JPEG, well under 500 KiB), and a decoded 2 MiB image still fits
    /// comfortably in memory even before the pixel cap in `BrowserArtwork` takes effect.
    static let maxBytes = 2 * 1024 * 1024

    /// Ephemeral, delegate-owning session so the redirect block and the response timeout actually apply.
    /// Lives for the app's lifetime; invalidation isn't needed.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: Delegate(), delegateQueue: nil)
    }()

    /// `url`'s body if it's https, its host doesn't look local, it resolves only to public addresses, nothing
    /// redirects, the response's MIME type is an image, and the body fits within `maxBytes`. nil otherwise;
    /// callers decode as before.
    static func fetchImage(_ url: URL) async -> Data? {
        guard url.scheme == "https" else { return nil }
        guard let host = url.host, !host.isEmpty else { return nil }
        guard !isBlockedHostname(host) else { return nil }
        guard await resolvesToPublicHost(host) else { return nil }
        do {
            let (bytes, response) = try await session.bytes(for: URLRequest(url: url))
            defer { bytes.task.cancel() }  // closes the connection if we bail out mid-stream
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            if let mime = http.mimeType, !mime.lowercased().hasPrefix("image/") { return nil }
            if http.expectedContentLength > Int64(maxBytes) { return nil }
            return try await readCapped(bytes, cap: maxBytes)
        } catch {
            return nil
        }
    }

    /// Collects at most `cap` bytes from `source`, returning the data if it fit or nil if the stream had
    /// more than `cap`. Pulled out so we can unit-test the cap without an HTTP server.
    static func readCapped<S: AsyncSequence>(_ source: S, cap: Int) async throws -> Data? where S.Element == UInt8 {
        var data = Data()
        data.reserveCapacity(min(cap, 64 * 1024))
        for try await byte in source {
            if data.count >= cap { return nil }
            data.append(byte)
        }
        return data
    }

    // --- Hostname filter (cheap, before DNS) ---

    /// Hostnames that always resolve to local scope: the literals and the private-use suffixes. Checked before
    /// DNS so a resolver that happens to return a public-looking IP for "localhost" still can't slip through.
    static func isBlockedHostname(_ host: String) -> Bool {
        let lower = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if lower.isEmpty { return true }
        if lower == "localhost" { return true }
        for suffix in [".local", ".localhost", ".internal"] where lower.hasSuffix(suffix) { return true }
        return false
    }

    // --- DNS filter ---

    /// Resolves `host` and returns true iff **every** address returned is routable public space. Any private
    /// address → false (DNS-rebinding defence: a hostname with mixed answers is treated as private).
    static func resolvesToPublicHost(_ host: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: resolveSync(host))
            }
        }
    }

    private static func resolveSync(_ host: String) -> Bool {
        // Fast path: parse numeric literals with inet_pton. Skips the system resolver entirely, which both
        // avoids the macOS Sequoia Local Network TCC prompt for a lookup we never need, and keeps the
        // classifier tests deterministic on headless CI (no resolver → no TCC path).
        var v4 = in_addr()
        if host.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 { return isPublicV4(v4) }
        var v6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 { return isPublicV6(v6) }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = Int32(SOCK_STREAM)
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, nil, &hints, &result)
        guard status == 0, let head = result else { return false }
        defer { freeaddrinfo(head) }
        var any = false
        var node: UnsafeMutablePointer<addrinfo>? = head
        while let current = node {
            any = true
            guard let addr = current.pointee.ai_addr else { return false }
            if !isPublic(addr) { return false }
            node = current.pointee.ai_next
        }
        return any
    }

    /// True for a routable public address. Private spaces (loopback, link-local, RFC1918, CGNAT, ULA,
    /// multicast, unspecified, IPv4-mapped-to-private, NAT64-to-private) → false.
    static func isPublic(_ addr: UnsafePointer<sockaddr>) -> Bool {
        switch Int32(addr.pointee.sa_family) {
        case AF_INET:
            return addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { isPublicV4($0.pointee.sin_addr) }
        case AF_INET6:
            return addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { isPublicV6($0.pointee.sin6_addr) }
        default:
            return false
        }
    }

    static func isPublicV4(_ addr: in_addr) -> Bool {
        let n = UInt32(bigEndian: addr.s_addr)
        let b0 = UInt8((n >> 24) & 0xff)
        let b1 = UInt8((n >> 16) & 0xff)
        if b0 == 0 { return false }                              // 0.0.0.0/8 unspecified
        if b0 == 127 { return false }                             // 127.0.0.0/8 loopback
        if b0 == 10 { return false }                              // 10.0.0.0/8 RFC1918
        if b0 == 100 && (b1 & 0xc0) == 64 { return false }        // 100.64.0.0/10 CGNAT
        if b0 == 169 && b1 == 254 { return false }                // 169.254.0.0/16 link-local
        if b0 == 172 && (b1 & 0xf0) == 16 { return false }        // 172.16.0.0/12 RFC1918
        if b0 == 192 && b1 == 168 { return false }                // 192.168.0.0/16 RFC1918
        if b0 >= 224 { return false }                             // 224/4 multicast + 240/4 reserved
        return true
    }

    static func isPublicV6(_ addr: in6_addr) -> Bool {
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return false }
        if bytes.allSatisfy({ $0 == 0 }) { return false }                                       // :: unspecified
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return false }             // ::1 loopback
        if bytes[0] == 0xff { return false }                                                    // ff00::/8 multicast
        if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return false }                       // fe80::/10 link-local
        if (bytes[0] & 0xfe) == 0xfc { return false }                                           // fc00::/7 ULA
        let isV4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff
        let isNat64 = bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xff && bytes[3] == 0x9b
            && bytes[4..<12].allSatisfy { $0 == 0 }
        if isV4Mapped || isNat64 {
            var v4 = in_addr()
            let packed = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            v4.s_addr = packed.bigEndian
            return isPublicV4(v4)
        }
        return true
    }

    // --- Redirect-blocking delegate ---

    /// Denies every HTTP redirect. Simpler and safer than re-validating a redirect target's host and IP: a
    /// legitimate CDN image should answer 200 directly, not bounce.
    private final class Delegate: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession,
                        task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
