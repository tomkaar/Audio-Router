import Foundation
import Testing
@testable import ArloAudioRouter

/// The browser extension's bridge: native messaging framing, the host's replies, and the host manifest. Nothing here
/// starts a host or touches a real browser's folder (manifests go to a temporary "home").
struct NativeMessagingTests {
    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func frameAddsLittleEndianLength() throws {
        let framed = try NativeMessaging.frame(json(#"{"a":1}"#))
        #expect(Array(framed.prefix(4)) == [7, 0, 0, 0])
        #expect(framed.dropFirst(4) == json(#"{"a":1}"#))
    }

    @Test func frameRefusesWhatChromeWouldDrop() {
        #expect(throws: NativeMessaging.FrameError.outgoingTooLarge(1_000_001)) {
            try NativeMessaging.frame(Data(count: 1_000_001))
        }
    }

    @Test func readerJoinsSplitChunksAndSplitsJoinedOnes() throws {
        let first = try NativeMessaging.frame(json(#"{"type":"hello"}"#))
        let second = try NativeMessaging.frame(json(#"{"type":"x"}"#))
        let stream = first + second

        var reader = NativeMessaging.Reader()
        // Byte by byte: nothing until the first message is whole.
        var messages: [Data] = []
        for byte in stream { messages += try reader.append(Data([byte])) }
        #expect(messages == [json(#"{"type":"hello"}"#), json(#"{"type":"x"}"#)])
        #expect(reader.pendingByteCount == 0)

        // All at once, plus half of a third one.
        var reader2 = NativeMessaging.Reader()
        let third = try NativeMessaging.frame(json(#"{"type":"later"}"#))
        let got = try reader2.append(stream + third.prefix(6))
        #expect(got.count == 2)
        #expect(reader2.pendingByteCount == 6)
        #expect(try reader2.append(third.dropFirst(6)) == [json(#"{"type":"later"}"#)])
    }

    @Test func readerStopsAtAnOversizedLength() {
        var reader = NativeMessaging.Reader()
        var length = UInt32(NativeMessaging.maxIncomingBytes + 1).littleEndian
        #expect(throws: NativeMessaging.FrameError.incomingTooLarge(NativeMessaging.maxIncomingBytes + 1)) {
            try reader.append(Data(bytes: &length, count: 4))
        }
    }
}

struct NativeHostTests {
    private let chrome = NativeHost.Browser(bundleID: "com.google.Chrome", name: "Google Chrome")

    @Test func recognisesABrowserLaunch() {
        #expect(NativeHost.isBrowserLaunch(arguments: ["/x/ArloAudioRouter", "chrome-extension://abc/"]))
        #expect(!NativeHost.isBrowserLaunch(arguments: ["/x/ArloAudioRouter"]))
        #expect(!NativeHost.isBrowserLaunch(arguments: ["/x/ArloAudioRouter", "-NSDocumentRevisionsDebugMode", "YES"]))
    }

    @Test func answersHelloWithVersionAndBrowser() throws {
        #expect(NativeHost.parse(Data(#"{"type":"hello"}"#.utf8)) == .hello)
        let reply = NativeHost.hello(version: "1.2.3", browser: chrome)
        let object = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(object["type"] as? String == "hello")
        #expect(object["app"] as? String == "ArloAudioRouter")
        #expect(object["version"] as? String == "1.2.3")
        let browser = try #require(object["browser"] as? [String: String])
        #expect(browser == ["bundleID": "com.google.Chrome", "name": "Google Chrome"])
    }

    @Test func unknownBrowserIsLeftOut() throws {
        let object = try #require(try JSONSerialization.jsonObject(with: NativeHost.hello(version: "1", browser: .init()))
                                  as? [String: Any])
        #expect((object["browser"] as? [String: Any])?.isEmpty == true)
    }

    @Test func sessionsArePassedOnAsThePutBody() throws {
        let message = Data(#"{"type":"sessions","sessions":[{"tabId":1,"title":"Song","state":"playing"}]}"#.utf8)
        guard case .sessions(let body) = NativeHost.parse(message) else {
            Issue.record("not a sessions message")
            return
        }
        let put = try JSONDecoder().decode(API.PutBrowserSessions.self, from: body)
        #expect(put.sessions.map(\.tabId) == [1])
        #expect(put.sessions.first?.title == "Song")
    }

    @Test func unknownOrUnreadableMessagesAreNotForwarded() {
        for message in [#"{"type":"nope"}"#, "not json", #"{"type":"sessions"}"#, #"{"sessions":[]}"#] {
            guard case .unreadable = NativeHost.parse(Data(message.utf8)) else {
                Issue.record("\(message) should be unreadable")
                continue
            }
        }
    }
}

struct BrowserHostManifestTests {
    private func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "ArloAudioRouterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    @Test func manifestNamesHostPathAndExtension() throws {
        let data = BrowserHostManifest.json(executablePath: "/Applications/ArloAudioRouter.app/Contents/MacOS/ArloAudioRouter")
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["name"] as? String == "com.tommyk.arloaudiorouter")
        #expect(object["type"] as? String == "stdio")
        #expect(object["path"] as? String == "/Applications/ArloAudioRouter.app/Contents/MacOS/ArloAudioRouter")
        #expect(object["allowed_origins"] as? [String] == ["chrome-extension://oonpihdjfcceobdjooiehggbdkfblknl/"])
    }

    @Test func writesOnlyForAnInstalledBrowserAndOnlyWhenChanged() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let chrome = try #require(BrowserHostManifest.browsers(home: home).first)

        #expect(try BrowserHostManifest.install(for: chrome, executablePath: "/a") == .browserNotInstalled)
        #expect(!FileManager.default.fileExists(atPath: chrome.manifestURL.path))

        try FileManager.default.createDirectory(at: chrome.supportFolder, withIntermediateDirectories: true)
        #expect(try BrowserHostManifest.install(for: chrome, executablePath: "/a") == .written)
        #expect(try Data(contentsOf: chrome.manifestURL) == BrowserHostManifest.json(executablePath: "/a"))
        #expect(chrome.manifestURL.path.hasSuffix(
            "Library/Application Support/Google/Chrome/NativeMessagingHosts/com.tommyk.arloaudiorouter.json"))

        #expect(try BrowserHostManifest.install(for: chrome, executablePath: "/a") == .unchanged)
        #expect(try BrowserHostManifest.install(for: chrome, executablePath: "/b") == .written)
        #expect(try Data(contentsOf: chrome.manifestURL) == BrowserHostManifest.json(executablePath: "/b"))
    }

    @Test func eachInstalledChromiumBrowserGetsItsOwnManifest() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appending(path: "Library/Application Support")
        for folder in ["Microsoft Edge", "Arc/User Data"] {
            try FileManager.default.createDirectory(at: support.appending(path: folder), withIntermediateDirectories: true)
        }

        BrowserHostManifest.installAll(executablePath: "/a", home: home)

        let written = BrowserHostManifest.browsers(home: home)
            .filter { FileManager.default.fileExists(atPath: $0.manifestURL.path) }
        #expect(written.map(\.name) == ["Microsoft Edge", "Arc"])
        #expect(written.map { $0.manifestURL.path(percentEncoded: false).replacing(support.path(percentEncoded: false), with: "") } == [
            "/Microsoft Edge/NativeMessagingHosts/com.tommyk.arloaudiorouter.json",
            "/Arc/User Data/NativeMessagingHosts/com.tommyk.arloaudiorouter.json",
        ])
        // Browsers that aren't installed get nothing, not even a folder.
        #expect(!FileManager.default.fileExists(atPath: support.appending(path: "Google").path))
        #expect(!FileManager.default.fileExists(atPath: support.appending(path: "BraveSoftware").path))
    }
}
