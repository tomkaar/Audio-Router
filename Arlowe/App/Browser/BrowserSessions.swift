import Foundation
import Observation

/// What a browser tab plays, as the browser extension reports it (phase 13). Plain values; the JSON shape is
/// `API.PutBrowserSession` / `API.BrowserSession`.
struct BrowserTabSession: Equatable, Sendable {
    enum State: String, Sendable {
        case playing, paused
    }

    struct Artwork: Equatable, Sendable {
        /// Where the page says the image is (an https address so far).
        let src: String
        /// The page's size hint, e.g. "300x300"; nil if it gave none.
        let sizes: String?
    }

    /// The browser's own ID for the tab: unique within that browser while the tab is open.
    let tabID: Int
    var title: String
    var artist: String
    var album: String
    var artwork: [Artwork]
    var state: State
    /// Seconds into the media at `positionDate`.
    var position: TimeInterval?
    /// The media's length in seconds; nil when unknown or live.
    var duration: TimeInterval?
    /// When `position` was read, by the browser's clock (the same Mac's).
    var positionDate: Date?
    var isLive: Bool
    /// The page's player is muted: the tab plays, silently.
    var muted: Bool
    var canPrevious: Bool
    var canNext: Bool
    var canSeek: Bool
    /// The tab's address, if the browser sent it.
    var url: String?
}

/// A command for one tab, sent to its browser over that browser's commands stream.
enum BrowserCommand: Equatable, Sendable {
    case playPause, previous, next
    case seek(TimeInterval)
    /// Bring the tab to the front: select it in its window and focus that window.
    case focus

    /// The panel's buttons, for a tab.
    init(_ command: MediaCommand) {
        switch command {
        case .previous: self = .previous
        case .playPause: self = .playPause
        case .next: self = .next
        }
    }
}

enum BrowserSessionsError: Error, Equatable {
    /// No commands stream open for that browser ID: the host isn't connected (or has gone).
    case notConnected
    /// The browser is connected, but has no session for that tab.
    case tabNotFound
}

/// The browsers connected through the extension's native messaging host, and what their tabs play (13.2.2).
///
/// **A browser is connected while its commands stream is open** (`GET /v1/browsers/{id}/commands`, which the host
/// keeps open for as long as it runs). That stream is also the liveness check: when it ends (the host quit, Chrome
/// closed, the extension was turned off), the browser and its sessions are dropped. So a vanished browser can't leave
/// stale "playing" tabs behind.
///
/// Sessions arrive separately, as the whole list each time (`PUT /v1/browsers/{id}/sessions`), so there's never a
/// partial update to merge.
@MainActor
@Observable
final class BrowserSessions {
    struct Browser: Equatable, Sendable {
        /// Made up by the host when it starts (a UUID): one per host process.
        let id: String
        /// The browser app, as the host found it (its parent process); nil when unknown.
        let bundleID: String?
        let name: String?
        let connectedAt: Date
        var sessions: [BrowserTabSession]
    }

    /// Connected browsers, by ID. Observed: the API state lists their sessions, and the event stream must notice.
    private(set) var browsers: [String: Browser] = [:]
    let artwork = BrowserArtwork()

    /// Each browser's open commands stream. The token tells a replaced stream from the current one: when a host
    /// reconnects with the same ID, the old stream's end must not drop the new connection.
    @ObservationIgnored private var streams: [String: (token: UUID, continuation: AsyncStream<String>.Continuation)] = [:]
    @ObservationIgnored private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Connected browsers, oldest connection first.
    var connected: [Browser] {
        browsers.values.sorted { ($0.connectedAt, $0.id) < ($1.connectedAt, $1.id) }
    }

    /// Opens browser `id`'s commands stream: its first event is `connected`, then one `command` event per
    /// `send(_:to:)`. Replaces a stream already open for that ID (it's finished); the sessions are kept.
    func connect(id: String, bundleID: String?, name: String?) -> AsyncStream<String> {
        // Commands are few and each matters: keep up to 100 for a slow reader rather than only the newest.
        let (stream, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(100))
        let token = UUID()
        if let old = streams[id] {
            streams[id] = nil  // first, so the old stream's end doesn't count as this browser leaving
            old.continuation.finish()
        }
        streams[id] = (token, continuation)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.streamEnded(id: id, token: token) }
        }
        let existing = browsers[id]
        browsers[id] = Browser(id: id, bundleID: bundleID ?? existing?.bundleID, name: name ?? existing?.name,
                               connectedAt: existing?.connectedAt ?? now(), sessions: existing?.sessions ?? [])
        Log.browser.info("Browser connected: \(name ?? "?", privacy: .public) (\(bundleID ?? "?", privacy: .public)), id \(id, privacy: .public)")
        continuation.yield(HTTPResponse.event("connected", data: #"{"id":"\#(id)"}"#))
        return stream
    }

    /// Replaces browser `id`'s sessions with `sessions`.
    func update(id: String, sessions: [BrowserTabSession]) throws(BrowserSessionsError) {
        guard browsers[id] != nil, streams[id] != nil else { throw .notConnected }
        guard browsers[id]?.sessions != sessions else { return }  // unchanged: no observation change, no event
        artwork.retain(browserID: id, keys: Set(sessions.compactMap { BrowserArtwork.Key(browserID: id, session: $0) }))
        browsers[id]?.sessions = sessions
    }

    func requestArtwork(_ key: BrowserArtwork.Key) {
        guard let stream = streams[key.browserID],
              let session = browsers[key.browserID]?.sessions.first(where: { $0.tabID == key.tabID }),
              BrowserArtwork.Key(browserID: key.browserID, session: session) == key,
              let requestID = artwork.request(key)
        else { return }
        let data = #"{"tabId":\#(key.tabID),"requestId":"\#(requestID.uuidString)"}"#
        stream.continuation.yield(HTTPResponse.event("artwork-request", data: data))
    }

    /// Sends `command` for tab `tabID` to browser `id`.
    func send(_ command: BrowserCommand, tabID: Int, to id: String) throws(BrowserSessionsError) {
        guard let stream = streams[id], let browser = browsers[id] else { throw .notConnected }
        guard browser.sessions.contains(where: { $0.tabID == tabID }) else { throw .tabNotFound }
        stream.continuation.yield(HTTPResponse.event("command", data: Self.json(command, tabID: tabID)))
    }

    /// Ends every commands stream (when the app quits). The browsers are dropped as the streams end.
    func finishAll() {
        streams.values.forEach { $0.continuation.finish() }
    }

    private func streamEnded(id: String, token: UUID) {
        guard streams[id]?.token == token else { return }  // a replaced stream: the browser is still connected
        streams[id] = nil
        let browser = browsers.removeValue(forKey: id)
        artwork.retain(browserID: id, keys: [])
        Log.browser.info("Browser disconnected: \(browser?.name ?? "?", privacy: .public), id \(id, privacy: .public)")
    }

    /// The command as the extension reads it: `{"command":"seek","position":60,"tabId":12}`.
    static func json(_ command: BrowserCommand, tabID: Int) -> String {
        var object: [String: Any] = ["tabId": tabID]
        switch command {
        case .playPause: object["command"] = "playPause"
        case .previous: object["command"] = "previous"
        case .next: object["command"] = "next"
        case .focus: object["command"] = "focus"
        case .seek(let position):
            object["command"] = "seek"
            object["position"] = position
        }
        // Only numbers and strings: this can't fail. Compact (one line), as SSE data must be.
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
