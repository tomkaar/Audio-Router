import Darwin
import Foundation
import Testing
@testable import Arlowe

/// `SafeImageFetcher`'s SSRF guard: the hostname filter, the IPv4 / IPv6 classifiers, and that `fetchImage`
/// refuses blocked destinations before any network call. The classifier tests build addresses with
/// `inet_pton`, so nothing here needs DNS.
struct SafeImageFetcherTests {
    // --- Hostname filter (runs before DNS) ---

    @Test func localhostLiteralAndPrivateSuffixesBlocked() {
        #expect(SafeImageFetcher.isBlockedHostname("localhost"))
        #expect(SafeImageFetcher.isBlockedHostname("LOCALHOST"))
        #expect(SafeImageFetcher.isBlockedHostname("localhost."))                // trailing dot still blocked
        #expect(SafeImageFetcher.isBlockedHostname("router.local"))
        #expect(SafeImageFetcher.isBlockedHostname("printer.LAN.local"))
        #expect(SafeImageFetcher.isBlockedHostname("corp.internal"))
        #expect(SafeImageFetcher.isBlockedHostname("thing.localhost"))
        #expect(SafeImageFetcher.isBlockedHostname(""))
    }

    @Test func publicHostnamesAllowed() {
        #expect(!SafeImageFetcher.isBlockedHostname("example.com"))
        #expect(!SafeImageFetcher.isBlockedHostname("i.scdn.co"))
        #expect(!SafeImageFetcher.isBlockedHostname("cdn.example.org"))
        #expect(!SafeImageFetcher.isBlockedHostname("localhostish.com"))         // only exact literal
        #expect(!SafeImageFetcher.isBlockedHostname("local.example.com"))        // suffix must match a label
    }

    // --- IPv4 classifier ---

    @Test func privateIPv4RangesRejected() {
        for ip in [
            "0.0.0.0", "0.1.2.3",                          // 0.0.0.0/8
            "127.0.0.1", "127.255.255.254",                // loopback
            "10.0.0.1", "10.255.255.254",                  // RFC1918
            "100.64.0.1", "100.127.255.254",               // CGNAT
            "169.254.1.1", "169.254.169.254",              // link-local (incl. AWS metadata)
            "172.16.0.1", "172.31.255.254",                // RFC1918
            "192.168.0.1", "192.168.255.254",              // RFC1918
            "224.0.0.1", "239.255.255.255",                // multicast
            "240.0.0.1", "255.255.255.255",                // reserved + broadcast
        ] {
            #expect(!SafeImageFetcher.isPublicV4(parseV4(ip)), "\(ip) should be private")
        }
    }

    @Test func publicIPv4Allowed() {
        for ip in [
            "1.1.1.1", "8.8.8.8", "185.199.108.133",       // real public
            "100.63.255.255", "100.128.0.1",               // either side of the CGNAT range
            "172.15.0.1", "172.32.0.1",                    // either side of 172.16/12
            "192.167.0.1", "192.169.0.1",                  // either side of 192.168/16
            "223.255.255.254",                              // last address before multicast
        ] {
            #expect(SafeImageFetcher.isPublicV4(parseV4(ip)), "\(ip) should be public")
        }
    }

    // --- IPv6 classifier ---

    @Test func privateIPv6RangesRejected() {
        for ip in [
            "::",                                           // unspecified
            "::1",                                          // loopback
            "fe80::1", "febf:ffff::",                       // link-local
            "fc00::1", "fdff::1",                           // ULA
            "ff00::1", "ff02::1",                           // multicast
            "::ffff:127.0.0.1",                             // v4-mapped loopback
            "::ffff:10.0.0.1",                              // v4-mapped RFC1918
            "::ffff:169.254.169.254",                       // v4-mapped AWS metadata
            "64:ff9b::7f00:1",                              // NAT64 to loopback
            "64:ff9b::0a00:1",                              // NAT64 to 10.0.0.1
        ] {
            #expect(!SafeImageFetcher.isPublicV6(parseV6(ip)), "\(ip) should be private")
        }
    }

    @Test func publicIPv6Allowed() {
        for ip in [
            "2606:4700:4700::1111",                         // Cloudflare
            "2001:4860:4860::8888",                         // Google
            "::ffff:8.8.8.8",                               // v4-mapped public
            "64:ff9b::0808:0808",                           // NAT64 to 8.8.8.8
        ] {
            #expect(SafeImageFetcher.isPublicV6(parseV6(ip)), "\(ip) should be public")
        }
    }

    // --- fetchImage end-to-end: rejection paths (no network) ---

    @Test func wrongSchemeRejected() async {
        #expect(await SafeImageFetcher.fetchImage(URL(string: "http://example.com/a.jpg")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "file:///etc/passwd")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "data:image/png;base64,iVBORw0KGgo=")!) == nil)
    }

    @Test func localHostnamesRejectedBeforeDNS() async {
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://localhost/a.jpg")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://router.local/a.jpg")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://host.internal/a.jpg")!) == nil)
    }

    @Test func privateIPLiteralsRejected() async {
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://127.0.0.1/a.jpg")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://10.0.0.1/a.jpg")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://169.254.169.254/latest/meta-data/")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://[::1]/a.jpg")!) == nil)
        #expect(await SafeImageFetcher.fetchImage(URL(string: "https://[fe80::1]/a.jpg")!) == nil)
    }

    // --- Byte cap ---

    @Test func readCappedReturnsAllBytesUnderTheCap() async throws {
        let payload: [UInt8] = (0..<500).map { UInt8($0 & 0xff) }
        let data = try await SafeImageFetcher.readCapped(asyncBytes(payload), cap: 1024)
        #expect(data == Data(payload))
    }

    @Test func readCappedReturnsAllBytesAtTheCap() async throws {
        let payload: [UInt8] = Array(repeating: 0xab, count: 1024)
        let data = try await SafeImageFetcher.readCapped(asyncBytes(payload), cap: 1024)
        #expect(data?.count == 1024)
    }

    @Test func readCappedReturnsNilWhenSourceExceedsTheCap() async throws {
        let payload: [UInt8] = Array(repeating: 0xff, count: 2049)
        let data = try await SafeImageFetcher.readCapped(asyncBytes(payload), cap: 2048)
        #expect(data == nil)
    }

    @Test func readCappedReturnsEmptyDataForEmptySource() async throws {
        let data = try await SafeImageFetcher.readCapped(asyncBytes([]), cap: 1024)
        #expect(data == Data())
    }

    @Test func readCappedPropagatesStreamErrors() async {
        struct BoomError: Error {}
        let stream = AsyncThrowingStream<UInt8, Error> { continuation in
            continuation.yield(1)
            continuation.finish(throwing: BoomError())
        }
        await #expect(throws: BoomError.self) {
            _ = try await SafeImageFetcher.readCapped(stream, cap: 1024)
        }
    }

    // --- Helpers ---

    private func asyncBytes(_ bytes: [UInt8]) -> AsyncStream<UInt8> {
        AsyncStream { continuation in
            for byte in bytes { continuation.yield(byte) }
            continuation.finish()
        }
    }

    private func parseV4(_ s: String) -> in_addr {
        var addr = in_addr()
        let ok = s.withCString { inet_pton(AF_INET, $0, &addr) }
        precondition(ok == 1, "parseV4 failed for \(s)")
        return addr
    }

    private func parseV6(_ s: String) -> in6_addr {
        var addr = in6_addr()
        let ok = s.withCString { inet_pton(AF_INET6, $0, &addr) }
        precondition(ok == 1, "parseV6 failed for \(s)")
        return addr
    }
}
