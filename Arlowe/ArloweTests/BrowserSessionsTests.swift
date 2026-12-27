import Foundation
import Testing
@testable import Arlowe

/// `BrowserSessions`: browsers connect through their commands stream, report sessions, get commands, and go when
/// the stream ends. No browser, no host: streams are read directly.
@MainActor
struct BrowserSessionsTests {
    private func tab(_ id: Int, _ title: String = "Song", state: BrowserTabSession.State = .playing) -> BrowserTabSession {
        BrowserTabSession(tabID: id, title: title, artist: "", album: "", artwork: [], state: state, position: 0,
                          duration: 100, positionDate: nil, isLive: false, muted: false, canPrevious: false,
                          canNext: false, canSeek: true, url: nil)
    }

    @Test func connectSaysConnectedFirst() async {
        let browsers = BrowserSessions()
        var events = browsers.connect(id: "a", bundleID: "com.google.Chrome", name: "Google Chrome").makeAsyncIterator()
        #expect(await events.next() == "event: connected\ndata: {\"id\":\"a\"}\n\n")
        #expect(browsers.browsers["a"]?.name == "Google Chrome")
    }

    @Test func sessionsNeedAConnectedBrowser() throws {
        let browsers = BrowserSessions()
        #expect(throws: BrowserSessionsError.notConnected) { try browsers.update(id: "a", sessions: [tab(1)]) }
        _ = browsers.connect(id: "a", bundleID: nil, name: nil)
        try browsers.update(id: "a", sessions: [tab(1), tab(2)])
        #expect(browsers.browsers["a"]?.sessions.map(\.tabID) == [1, 2])
        try browsers.update(id: "a", sessions: [tab(2)])  // the whole list each time: tab 1 is gone
        #expect(browsers.browsers["a"]?.sessions.map(\.tabID) == [2])
    }

    @Test func commandsGoToTheBrowsersStream() async throws {
        let browsers = BrowserSessions()
        var events = browsers.connect(id: "a", bundleID: nil, name: nil).makeAsyncIterator()
        _ = await events.next()  // connected
        try browsers.update(id: "a", sessions: [tab(7)])

        try browsers.send(.playPause, tabID: 7, to: "a")
        try browsers.send(.seek(60.5), tabID: 7, to: "a")
        #expect(await events.next() == "event: command\ndata: {\"command\":\"playPause\",\"tabId\":7}\n\n")
        #expect(await events.next() == "event: command\ndata: {\"command\":\"seek\",\"position\":60.5,\"tabId\":7}\n\n")

        #expect(throws: BrowserSessionsError.tabNotFound) { try browsers.send(.next, tabID: 8, to: "a") }
        #expect(throws: BrowserSessionsError.notConnected) { try browsers.send(.next, tabID: 7, to: "b") }
    }

    @Test func theStreamEndingDropsTheBrowserAndItsSessions() async throws {
        let browsers = BrowserSessions()
        let stream = browsers.connect(id: "a", bundleID: nil, name: nil)
        try browsers.update(id: "a", sessions: [tab(1)])
        // What the server does when the host hangs up: it cancels the task reading the stream.
        let reader = Task { for await _ in stream {} }
        reader.cancel()
        #expect(await waitUntil { browsers.browsers.isEmpty })
    }

    @Test func reconnectingWithTheSameIDKeepsTheBrowser() async throws {
        let browsers = BrowserSessions()
        let first = browsers.connect(id: "a", bundleID: "com.google.Chrome", name: "Google Chrome")
        try browsers.update(id: "a", sessions: [tab(1)])
        var second = browsers.connect(id: "a", bundleID: nil, name: nil).makeAsyncIterator()

        // The first stream was finished; its end must not drop the browser the second one connected.
        var drained = 0
        for await _ in first { drained += 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(browsers.browsers["a"]?.sessions.map(\.tabID) == [1])
        #expect(browsers.browsers["a"]?.name == "Google Chrome")  // kept when the new connection didn't say

        _ = await second.next()  // connected
        try browsers.send(.next, tabID: 1, to: "a")
        #expect(await second.next()?.contains("\"next\"") == true)
    }

    @Test func connectedBrowsersOldestFirst() {
        var clock = Date(timeIntervalSince1970: 1000)
        let browsers = BrowserSessions(now: { clock })
        _ = browsers.connect(id: "z", bundleID: nil, name: nil)
        clock += 5
        _ = browsers.connect(id: "a", bundleID: nil, name: nil)
        #expect(browsers.connected.map(\.id) == ["z", "a"])
    }
}

/// The `/v1/browsers/…` routes and `browserSessions` in the state, through `handleAPI` (APIRoutesTests' fake model).
extension APIRoutesTests {
    private var playing: String { #"{"sessions":[{"tabId":12,"title":"Song","artist":"Artist","state":"playing","position":30,"duration":200,"readAt":1797962331019,"canNext":true,"artwork":[{"src":"https://i.scdn.co/a.jpg","sizes":"300x300"}]}]}"# }

    private func errorCode(_ response: HTTPResponse) -> String? {
        (try? JSONDecoder().decode(APIErrorBody.self, from: response.body))?.error.code
    }

    @Test func browserSessionsShowInTheState() async throws {
        let stream = try call("GET", "/v1/browsers/test/commands?bundleID=com.google.Chrome&name=Google%20Chrome")
        #expect(stream.status == .ok)
        #expect(stream.events != nil)

        let put = try call("PUT", "/v1/browsers/test/sessions", body: playing)
        #expect(put.status == .noContent)

        let state = try JSONDecoder().decode(API.State.self, from: try call("GET", "/v1/state").body)
        let session = try #require(state.browserSessions.first)
        #expect(session.browserId == "test")
        #expect(session.browserBundleId == "com.google.Chrome")
        #expect(session.browserName == "Google Chrome")
        #expect(session.tabId == 12)
        #expect(session.title == "Song" && session.artist == "Artist" && session.album == "")
        #expect(session.state == "playing")
        #expect(session.position == 30 && session.duration == 200)
        #expect(session.readAt == 1797962331019)
        #expect(session.canNext && !session.canPrevious && !session.muted && !session.isLive)
        #expect(session.artwork == [API.Artwork(src: "https://i.scdn.co/a.jpg", sizes: "300x300")])
    }

    /// The session's field names are the contract with the panel's and Raycast's clients: pin them, as for the rest.
    @Test func browserSessionFieldNamesAreTheContract() throws {
        _ = try call("GET", "/v1/browsers/test/commands?bundleID=com.google.Chrome&name=Chrome")
        _ = try call("PUT", "/v1/browsers/test/sessions", body: playing)
        let json = try #require(try JSONSerialization.jsonObject(with: call("GET", "/v1/state").body) as? [String: Any])
        let session = try #require((json["browserSessions"] as? [[String: Any]])?.first)
        #expect(Set(session.keys) == ["browserId", "browserBundleId", "browserName", "tabId", "title", "artist", "album",
                                      "artwork", "state", "position", "duration", "readAt", "isLive", "muted",
                                      "canPrevious", "canNext", "canSeek"])  // url left out: not sent
    }

    @Test func browserSessionsRefuseAnUnconnectedBrowserAndBadBodies() throws {
        let unconnected = try call("PUT", "/v1/browsers/nobody/sessions", body: playing)
        #expect(unconnected.status == .conflict)
        #expect(errorCode(unconnected) == "browser_not_connected")

        _ = try call("GET", "/v1/browsers/test/commands")
        #expect(errorCode(try call("PUT", "/v1/browsers/test/sessions", body: "[]")) == "invalid_body")
        #expect(errorCode(try call("PUT", "/v1/browsers/test/sessions",
                                   body: #"{"sessions":[{"tabId":1,"title":"x","state":"stopped"}]}"#)) == "invalid_session")
        #expect(errorCode(try call("PUT", "/v1/browsers/test/sessions",
                                   body: #"{"sessions":[{"tabId":1,"title":"x","state":"paused","position":-1}]}"#)) == "invalid_session")
        // The direct API still rejects timings outside the supported range.
        #expect(errorCode(try call("PUT", "/v1/browsers/test/sessions",
                                   body: #"{"sessions":[{"tabId":1,"title":"x","state":"paused","duration":1e20}]}"#)) == "invalid_session")
        #expect(errorCode(try call("PUT", "/v1/browsers/test/sessions",
                                   body: #"{"sessions":[{"tabId":1,"title":"x","state":"paused","position":1e20}]}"#)) == "invalid_session")
        #expect(errorCode(try call("PUT", "/v1/browsers/test/sessions",
                                   body: #"{"sessions":[{"tabId":1,"title":"a","state":"paused"},{"tabId":1,"title":"b","state":"paused"}]}"#)) == "invalid_session")
        #expect(errorCode(try call("GET", "/v1/browsers/bad%20id/commands")) == "invalid_browser_id")
        #expect(try call("DELETE", "/v1/browsers/test/sessions").status == .methodNotAllowed)
    }

    @Test func legacyBrowserTimingsDoNotPreventOtherTabsFromUpdating() throws {
        let tooLong = Int(AppModel.maxBrowserSeconds) + 1
        let message = Data("""
            {"type":"sessions","sessions":[
                {"tabId":1,"title":"Radio","state":"playing","duration":\(tooLong),"position":30},
                {"tabId":2,"title":"Song","state":"paused","duration":200,"position":\(tooLong)},
                {"tabId":3,"title":"Podcast","state":"playing","duration":300,"position":45}
            ]}
            """.utf8)
        guard case .sessions(let body) = NativeHost.parse(message) else {
            Issue.record("expected a sessions body")
            return
        }

        _ = try call("GET", "/v1/browsers/test/commands")
        #expect(try call("PUT", "/v1/browsers/test/sessions", body: String(decoding: body, as: UTF8.self)).status == .noContent)
        let state = try JSONDecoder().decode(API.State.self, from: try call("GET", "/v1/state").body)
        let sessions = state.browserSessions.sorted { $0.tabId < $1.tabId }
        #expect(sessions.map(\.tabId) == [1, 2, 3])
        #expect(sessions.map(\.duration) == [nil, 200, 300])
        #expect(sessions.map(\.position) == [30, nil, 45])
    }

    @Test func postedCommandsReachTheCommandsStream() async throws {
        let stream = try #require(try call("GET", "/v1/browsers/test/commands").events)
        var events = stream.makeAsyncIterator()
        #expect(await events.next()?.hasPrefix("event: connected") == true)
        _ = try call("PUT", "/v1/browsers/test/sessions", body: playing)

        let pause = try call("POST", "/v1/browsers/test/commands", body: #"{"tabId":12,"command":"playPause"}"#)
        #expect(pause.status == .accepted)
        #expect(await events.next() == "event: command\ndata: {\"command\":\"playPause\",\"tabId\":12}\n\n")

        #expect(errorCode(try call("POST", "/v1/browsers/test/commands", body: #"{"tabId":99,"command":"next"}"#)) == "tab_not_found")
        #expect(errorCode(try call("POST", "/v1/browsers/other/commands", body: #"{"tabId":12,"command":"next"}"#)) == "browser_not_found")
        #expect(errorCode(try call("POST", "/v1/browsers/test/commands", body: #"{"tabId":12,"command":"stop"}"#)) == "invalid_command")
        #expect(errorCode(try call("POST", "/v1/browsers/test/commands", body: #"{"tabId":12,"command":"seek"}"#)) == "invalid_position")
    }

    @Test func stateHasNoBrowserSessionsWithoutTheExtension() throws {
        let state = try JSONDecoder().decode(API.State.self, from: try call("GET", "/v1/state").body)
        #expect(state.browserSessions.isEmpty)
    }
}
