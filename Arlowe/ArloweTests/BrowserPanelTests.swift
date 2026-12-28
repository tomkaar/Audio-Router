import AppKit
import Foundation
import Testing
@testable import Arlowe

/// What the panel makes of the browsers' tabs: sections, players, artwork. No browser, no network.
@MainActor
struct BrowserPanelTests {
    private func tab(_ id: Int, _ title: String = "Song", artwork: [BrowserTabSession.Artwork] = [],
                     isLive: Bool = false) -> BrowserTabSession {
        BrowserTabSession(tabID: id, title: title, artist: "Artist", album: "Album", artwork: artwork, state: .playing,
                          position: 30, duration: 200, positionDate: Date(timeIntervalSince1970: 1000), isLive: isLive,
                          muted: false, canPrevious: true, canNext: false, canSeek: true, url: nil)
    }

    private func browser(_ id: String, _ bundleID: String?, _ name: String?, _ sessions: [BrowserTabSession],
                         at time: TimeInterval = 0) -> BrowserSessions.Browser {
        .init(id: id, bundleID: bundleID, name: name, connectedAt: Date(timeIntervalSince1970: time), sessions: sessions)
    }

    @Test func oneSectionPerBrowserAppSortedByName() {
        let groups = BrowserPanel.groups(from: [
            browser("c1", "com.google.Chrome", "Google Chrome", [tab(9), tab(2)]),
            browser("e1", "com.microsoft.edgemac", "Microsoft Edge", [tab(5)]),
            browser("c2", "com.google.Chrome", "Google Chrome", [tab(4)]),  // a second Chrome profile
            browser("x", "com.brave.Browser", "Brave Browser", []),          // nothing playing: no section
        ])
        #expect(groups.map(\.name) == ["Google Chrome", "Microsoft Edge"])
        #expect(groups.map(\.id) == ["com.google.Chrome", "com.microsoft.edgemac"])
        #expect(groups[0].tabs.map(\.session.tabID) == [2, 4, 9])
        #expect(groups[0].tabs.map(\.browserID) == ["c1", "c2", "c1"])  // commands go back the way each came
        #expect(groups[0].tabs[0].id == "c1#2")
    }

    @Test func aBrowserWithoutBundleIDIsGroupedByName() {
        let groups = BrowserPanel.groups(from: [browser("a", nil, "Test", [tab(1)]), browser("b", nil, nil, [tab(2)])])
        #expect(groups.map(\.name) == ["Browser", "Test"])
        #expect(groups.map(\.id) == ["b", "Test"])
    }

    @Test func aTabAsAPlayer() {
        let artwork: [BrowserTabSession.Artwork] = [.init(src: "https://example.com/cover.jpg", sizes: "128x128")]
        let panelTab = BrowserPanel.Tab(browserID: "c1", bundleID: "com.google.Chrome",
                                        session: tab(7, "Video", artwork: artwork))
        let session = MediaSession(browserTab: panelTab)
        #expect(session.bundleID == "com.google.Chrome")
        #expect(session.title == "Video" && session.artist == "Artist" && session.album == "Album")
        #expect(session.state == .playing)
        #expect(session.position == 30 && session.duration == 200)
        #expect(session.positionDate == Date(timeIntervalSince1970: 1000))
        #expect(session.trackID == "c1#7|Video")
        #expect(session.artworkURL == nil)

        let live = MediaSession(browserTab: .init(browserID: "c1", bundleID: nil, session: tab(8, isLive: true)))
        #expect(live.duration == nil)  // no progress bar for a live stream
    }

    @Test func eachBrowsersCollapsedStateIsRememberedOnItsOwn() {
        #expect(Collapsible.Key.browser("com.google.Chrome").rawValue == "browserCollapsed.com.google.Chrome")
        #expect(Collapsible.Key.browser("com.google.Chrome") != Collapsible.Key.browser("com.microsoft.edgemac"))
        #expect(Collapsible.Key.nowPlaying.rawValue == "nowPlayingCollapsed")  // unchanged: saved states still apply
    }

    @Test func panelButtonsAndFocusAsBrowserCommands() {
        #expect(BrowserCommand(.previous) == .previous)
        #expect(BrowserCommand(.playPause) == .playPause)
        #expect(BrowserCommand(.next) == .next)
        #expect(BrowserSessions.json(.focus, tabID: 3) == #"{"command":"focus","tabId":3}"#)
    }

    @Test func panelCommandsReachTheTabsBrowser() async throws {
        let browsers = BrowserSessions()
        var events = browsers.connect(id: "c1", bundleID: nil, name: nil).makeAsyncIterator()
        _ = await events.next()  // connected
        try browsers.update(id: "c1", sessions: [tab(7)])
        let panelTab = try #require(BrowserPanel.groups(from: browsers.connected).first?.tabs.first)
        try browsers.send(.seek(12), tabID: panelTab.session.tabID, to: panelTab.browserID)
        #expect(await events.next() == "event: command\ndata: {\"command\":\"seek\",\"position\":12,\"tabId\":7}\n\n")
    }

    @Test func coverCacheRejectsInvalidImagesAndKeepsBoundedThumbnails() throws {
        let session = tab(7, artwork: [.init(src: "https://example.com/cover.png", sizes: nil)])
        let key = try #require(BrowserArtwork.Key(browserID: "chrome", session: session))
        let cache = BrowserArtwork()
        let invalid = try #require(cache.request(key))
        cache.receive(.init(requestId: invalid, data: Data("invalid image".utf8)), browserID: "chrome")
        #expect(cache.images.isEmpty)

        let oversized = try #require(cache.request(key))
        cache.receive(.init(requestId: oversized, data: Data(count: BrowserArtwork.maxImageBytes + 1)), browserID: "chrome")
        #expect(cache.images.isEmpty)

        let valid = try #require(cache.request(key))
        #expect(cache.request(key) == nil)
        let data = try png(width: 384)
        cache.receive(.init(requestId: valid, data: data), browserID: "another-profile")
        #expect(cache.images.isEmpty)
        cache.receive(.init(requestId: valid, data: data), browserID: "chrome")
        let image = try #require(cache.images[key])
        #expect(image.size.width == 192)
        #expect(cache.request(key) == nil)

        cache.retain(browserID: "chrome", keys: [])
        #expect(cache.images.isEmpty)
    }

    @Test func coverRequestUsesTheTabsStreamAndLateRepliesAreIgnored() async throws {
        let browsers = BrowserSessions()
        var events = browsers.connect(id: "chrome", bundleID: nil, name: nil).makeAsyncIterator()
        _ = await events.next()
        let session = tab(7, artwork: [.init(src: "https://example.com/cover.png", sizes: nil)])
        try browsers.update(id: "chrome", sessions: [session])
        let key = try #require(BrowserArtwork.Key(browserID: "chrome", session: session))
        browsers.requestArtwork(key)

        var parser = ServerSentEventParser()
        let eventText = try #require(await events.next())
        let event = try #require(parser.append(Data(eventText.utf8)).first)
        #expect(event.name == "artwork-request")
        let object = try #require(try JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any])
        #expect(object["tabId"] as? Int == 7)
        let requestID = try #require((object["requestId"] as? String).flatMap(UUID.init(uuidString:)))

        try browsers.update(id: "chrome", sessions: [tab(7)])
        browsers.artwork.receive(.init(requestId: requestID, data: try png(width: 16)), browserID: "chrome")
        #expect(browsers.artwork.images.isEmpty)
    }
}

extension APIRoutesTests {
    @Test func focusIsAPostableCommand() async throws {
        let stream = try #require(try call("GET", "/v1/browsers/test/commands").events)
        var events = stream.makeAsyncIterator()
        _ = await events.next()
        _ = try call("PUT", "/v1/browsers/test/sessions", body: #"{"sessions":[{"tabId":4,"title":"x","state":"paused"}]}"#)
        #expect(try call("POST", "/v1/browsers/test/commands", body: #"{"tabId":4,"command":"focus"}"#).status == .accepted)
        #expect(await events.next() == "event: command\ndata: {\"command\":\"focus\",\"tabId\":4}\n\n")
    }

    @Test func browserArtworkIsAcceptedSeparatelyFromPlaybackState() async throws {
        let stream = try #require(try call("GET", "/v1/browsers/test/commands").events)
        var events = stream.makeAsyncIterator()
        _ = await events.next()
        let sessions = """
            {"sessions":[{"tabId":4,"title":"Song","state":"playing","artwork":[{"src":"https://example.com/cover.png"}]}]}
            """
        #expect(try call("PUT", "/v1/browsers/test/sessions", body: sessions).status == .noContent)
        let active = try #require(model.browsers.browsers["test"]?.sessions.first)
        let key = try #require(BrowserArtwork.Key(browserID: "test", session: active))
        model.browsers.requestArtwork(key)

        var parser = ServerSentEventParser()
        let eventText = try #require(await events.next())
        let event = try #require(parser.append(Data(eventText.utf8)).first)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any])
        let requestID = try #require(object["requestId"] as? String)
        let image = try png(width: 32).base64EncodedString()
        let reply = #"{"requestId":"\#(requestID)","data":"\#(image)"}"#
        #expect(try call("PUT", "/v1/browsers/test/artwork", body: reply).status == .noContent)
        #expect(model.browsers.artwork.images[key] != nil)
        #expect(model.browsers.browsers["test"]?.sessions == [active])
    }
}

@MainActor
private func png(width: Int) throws -> Data {
    let image = NSImage(size: NSSize(width: width, height: 16), flipped: false) { rect in
        NSColor.red.setFill()
        rect.fill()
        return true
    }
    let tiff = try #require(image.tiffRepresentation)
    let bitmap = try #require(NSBitmapImageRep(data: tiff))
    return try #require(bitmap.representation(using: .png, properties: [:]))
}
