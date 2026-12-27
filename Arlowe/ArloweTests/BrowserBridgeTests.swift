import Foundation
import Testing
@testable import Arlowe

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
        for byte in stream { messages += reader.append(Data([byte])).messages }
        #expect(messages == [json(#"{"type":"hello"}"#), json(#"{"type":"x"}"#)])
        #expect(reader.pendingByteCount == 0)

        // All at once, plus half of a third one.
        var reader2 = NativeMessaging.Reader()
        let third = try NativeMessaging.frame(json(#"{"type":"later"}"#))
        let got = reader2.append(stream + third.prefix(6))
        #expect(got.messages.count == 2)
        #expect(got.skippedOversized.isEmpty)
        #expect(reader2.pendingByteCount == 6)
        #expect(reader2.append(third.dropFirst(6)).messages == [json(#"{"type":"later"}"#)])
    }

    @Test func readerSkipsOversizedFrameAndResumes() throws {
        // A frame whose declared length exceeds the cap: the reader drops the header and the body, reports
        // the size, and parses the next frame normally.
        var oversizedLength = UInt32(NativeMessaging.maxIncomingBytes + 1).littleEndian
        var oversized = Data(bytes: &oversizedLength, count: 4)
        oversized.append(Data(repeating: 0x7a, count: NativeMessaging.maxIncomingBytes + 1))
        let next = try NativeMessaging.frame(json(#"{"type":"hello"}"#))

        var reader = NativeMessaging.Reader()
        let result = reader.append(oversized + next)
        #expect(result.skippedOversized == [NativeMessaging.maxIncomingBytes + 1])
        #expect(result.messages == [json(#"{"type":"hello"}"#)])
        #expect(reader.pendingByteCount == 0)
    }

    @Test func readerSkipsOversizedFrameAcrossChunks() {
        // Oversized header arrives alone; the body dribbles in, then a legitimate frame.
        var oversizedLength = UInt32(NativeMessaging.maxIncomingBytes + 100).littleEndian
        let header = Data(bytes: &oversizedLength, count: 4)
        let body = Data(repeating: 0x5a, count: NativeMessaging.maxIncomingBytes + 100)

        var reader = NativeMessaging.Reader()
        let first = reader.append(header)
        #expect(first.skippedOversized == [NativeMessaging.maxIncomingBytes + 100])
        #expect(first.messages.isEmpty)

        // Feed the oversized body in two chunks, then one real frame.
        let half = body.count / 2
        #expect(reader.append(body.prefix(half)) == NativeMessaging.AppendResult())
        #expect(reader.append(body.dropFirst(half)) == NativeMessaging.AppendResult())
        let real = try! NativeMessaging.frame(json(#"{"type":"x"}"#))
        #expect(reader.append(real).messages == [json(#"{"type":"x"}"#)])
    }
}

struct NativeHostTests {
    private let chrome = NativeHost.Browser(bundleID: "com.google.Chrome", name: "Google Chrome")

    @Test func recognisesABrowserLaunch() {
        #expect(NativeHost.isBrowserLaunch(arguments: ["/x/Arlowe", "chrome-extension://abc/"]))
        #expect(!NativeHost.isBrowserLaunch(arguments: ["/x/Arlowe"]))
        #expect(!NativeHost.isBrowserLaunch(arguments: ["/x/Arlowe", "-NSDocumentRevisionsDebugMode", "YES"]))
    }

    @Test func answersHelloWithVersionAndBrowser() throws {
        #expect(NativeHost.parse(Data(#"{"type":"hello"}"#.utf8)) == .hello)
        let reply = NativeHost.hello(version: "1.2.3", browser: chrome)
        let object = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(object["type"] as? String == "hello")
        #expect(object["app"] as? String == "Arlowe")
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
        let home = FileManager.default.temporaryDirectory.appending(path: "ArloweTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    @Test func manifestNamesHostPathAndExtension() throws {
        let data = BrowserHostManifest.json(executablePath: "/Applications/Arlowe.app/Contents/MacOS/Arlowe")
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["name"] as? String == "com.tommyk.arloweaudiorouter")
        #expect(object["type"] as? String == "stdio")
        #expect(object["path"] as? String == "/Applications/Arlowe.app/Contents/MacOS/Arlowe")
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
            "Library/Application Support/Google/Chrome/NativeMessagingHosts/com.tommyk.arloweaudiorouter.json"))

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
            "/Microsoft Edge/NativeMessagingHosts/com.tommyk.arloweaudiorouter.json",
            "/Arc/User Data/NativeMessagingHosts/com.tommyk.arloweaudiorouter.json",
        ])
        // Browsers that aren't installed get nothing, not even a folder.
        #expect(!FileManager.default.fileExists(atPath: support.appending(path: "Google").path))
        #expect(!FileManager.default.fileExists(atPath: support.appending(path: "BraveSoftware").path))
    }
}
