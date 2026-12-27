import AppKit
import Foundation
import Synchronization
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

    @Test func artworkIsTheSmallestBigEnoughHTTPSImage() {
        let art: [BrowserTabSession.Artwork] = [
            .init(src: "https://x/640.jpg", sizes: "640x640"),
            .init(src: "https://x/64.jpg", sizes: "64x64"),
            .init(src: "https://x/300.jpg", sizes: "300x300"),
            .init(src: "http://x/200.jpg", sizes: "200x200"),  // not https: never fetched
        ]
        #expect(BrowserPanel.bestArtwork(art, pixels: 128) == URL(string: "https://x/300.jpg"))
        #expect(BrowserPanel.bestArtwork(art, pixels: 1000) == URL(string: "https://x/640.jpg"))  // none big enough
        #expect(BrowserPanel.bestArtwork([.init(src: "https://x/a.png", sizes: nil)], pixels: 128) == URL(string: "https://x/a.png"))
        #expect(BrowserPanel.bestArtwork([.init(src: "blob:https://x/1", sizes: "512x512")], pixels: 128) == nil)
        #expect(BrowserPanel.bestArtwork([], pixels: 128) == nil)
    }

    @Test func sizeHints() {
        #expect(BrowserPanel.largestSide("300x300") == 300)
        #expect(BrowserPanel.largestSide("96x96 128x128") == 128)
        #expect(BrowserPanel.largestSide("512X256") == 256)
        #expect(BrowserPanel.largestSide("any") == nil)
    }

    @Test func aTabAsAPlayer() {
        let panelTab = BrowserPanel.Tab(browserID: "c1", bundleID: "com.google.Chrome", session: tab(7, "Video"))
        let session = MediaSession(browserTab: panelTab, artworkURL: URL(string: "https://x/a.jpg"))
        #expect(session.bundleID == "com.google.Chrome")
        #expect(session.title == "Video" && session.artist == "Artist" && session.album == "Album")
        #expect(session.state == .playing)
        #expect(session.position == 30 && session.duration == 200)
        #expect(session.positionDate == Date(timeIntervalSince1970: 1000))
        #expect(session.trackID == "c1#7|Video")

        let live = MediaSession(browserTab: .init(browserID: "c1", bundleID: nil, session: tab(8, isLive: true)), artworkURL: nil)
        #expect(live.duration == nil)  // no progress bar for a live stream
    }

    @Test func artworkIsDownloadedOncePerAddressAndOldOnesGo() async throws {
        let fetches = Mutex(0)
        let png = try #require(NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }.tiffRepresentation)
        let artwork = BrowserArtwork(capacity: 2) { _ in
            fetches.withLock { $0 += 1 }
            return png
        }
        let a = URL(string: "https://x/a")!, b = URL(string: "https://x/b")!, c = URL(string: "https://x/c")!
        await artwork.load(a)
        await artwork.load(a)
        #expect(fetches.withLock { $0 } == 1)
        #expect(artwork.images[a] != nil)
        await artwork.load(b)
        await artwork.load(c)
        #expect(artwork.images[a] == nil)  // the oldest, beyond the capacity
        #expect(artwork.images[b] != nil && artwork.images[c] != nil)
    }

    @Test func pixelBudgetAcceptsReasonableSizesAndRejectsHuge() {
        #expect(BrowserArtwork.isWithinPixelBudget(width: 1, height: 1))
        #expect(BrowserArtwork.isWithinPixelBudget(width: 640, height: 640))
        #expect(BrowserArtwork.isWithinPixelBudget(width: 4096, height: 4096))      // exact cap
        #expect(!BrowserArtwork.isWithinPixelBudget(width: 4097, height: 4096))     // one row over
        #expect(!BrowserArtwork.isWithinPixelBudget(width: 10_000, height: 10_000)) // decoded bomb
        #expect(!BrowserArtwork.isWithinPixelBudget(width: Int.max, height: 2))     // overflow-safe
        #expect(!BrowserArtwork.isWithinPixelBudget(width: 0, height: 100))         // bogus zero
        #expect(!BrowserArtwork.isWithinPixelBudget(width: -1, height: 100))        // bogus negative
    }

    @Test func loadStoresSmallImageAndSkipsUndecodableBytes() async throws {
        let png = try #require(NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }.tiffRepresentation)
        let artwork = BrowserArtwork(capacity: 2) { url in
            url.lastPathComponent == "bad" ? Data("not an image".utf8) : png
        }
        let good = URL(string: "https://x/good")!, bad = URL(string: "https://x/bad")!
        await artwork.load(good)
        await artwork.load(bad)
        #expect(artwork.images[good] != nil)       // small image stored
        #expect(artwork.images[bad] == nil)        // garbage bytes don't produce an image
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
}
