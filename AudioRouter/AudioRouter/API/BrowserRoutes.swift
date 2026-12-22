import Foundation

// The browser extension's part of the API (phase 13.2.2), used by the native messaging host (NativeHost.swift):
//
//   GET    /v1/browsers/{id}/commands   Server-Sent Events: `connected`, then one `command` per command for this
//                                       browser. Open = the browser is connected; closed = it and its sessions go.
//                                       Query: bundleID, name (the browser app, as the host found it).
//   PUT    /v1/browsers/{id}/sessions   the browser's tab sessions, the whole list: body {"sessions": [...]}
//   POST   /v1/browsers/{id}/commands   a command for one tab: body {"tabId", "command", "position"?}
//
// `{id}` is made up by the host (a UUID), one per host process. The sessions show in `/v1/state` as
// `browserSessions`.

extension API {
    /// Body of `PUT /v1/browsers/{id}/sessions`.
    struct PutBrowserSessions: Codable, Equatable, Sendable {
        let sessions: [PutBrowserSession]
    }

    /// One tab's session as the extension sends it. Only `tabId`, `title` and `state` are required.
    struct PutBrowserSession: Codable, Equatable, Sendable {
        let tabId: Int
        let title: String
        let artist: String?
        let album: String?
        let artwork: [Artwork]?
        /// "playing" | "paused"
        let state: String
        /// Seconds into the media at `readAt`.
        let position: Double?
        /// Seconds; absent when unknown or live.
        let duration: Double?
        /// When `position` was read: milliseconds since 1970 (JavaScript's `Date.now()`).
        let readAt: Double?
        let isLive: Bool?
        let muted: Bool?
        let canPrevious: Bool?
        let canNext: Bool?
        let canSeek: Bool?
        let url: String?
    }

    struct Artwork: Codable, Equatable, Sendable {
        let src: String
        /// The page's size hint, e.g. "300x300".
        let sizes: String?
    }

    /// One tab's session in `/v1/state` (`browserSessions`).
    struct BrowserSession: Codable, Equatable, Sendable {
        /// The connection it came over (one per browser host process).
        let browserId: String
        /// The browser app, e.g. "com.google.Chrome"; absent when the host couldn't tell.
        let browserBundleId: String?
        let browserName: String?
        let tabId: Int
        let title: String
        let artist: String
        let album: String
        let artwork: [Artwork]
        /// "playing" | "paused"
        let state: String
        let position: Double?
        let duration: Double?
        /// When `position` was read, milliseconds since 1970. While playing, the position now is
        /// `position + (Date.now() - readAt) / 1000`.
        let readAt: Double?
        let isLive: Bool
        let muted: Bool
        let canPrevious: Bool
        let canNext: Bool
        let canSeek: Bool
        let url: String?
    }

    /// Body of `POST /v1/browsers/{id}/commands`.
    struct PostBrowserCommand: Codable, Equatable, Sendable {
        let tabId: Int
        /// "playPause" | "previous" | "next" | "seek" | "focus"
        let command: String
        /// Seconds, for "seek".
        let position: Double?
    }
}

extension AppModel {
    /// The most sessions one browser may report: far more tabs than anyone plays at once, small enough to keep the
    /// state small.
    static let maxBrowserSessions = 100

    /// `/v1/browsers/{id}/{resource}`.
    func handleBrowserAPI(_ request: HTTPRequest, id: String, resource: String) -> HTTPResponse {
        guard Self.isValidBrowserID(id) else {
            return .error(.badRequest, code: "invalid_browser_id",
                          message: "\"\(id)\" is not a browser ID (1–64 letters, digits and '-')")
        }
        switch (resource, request.method) {
        case ("commands", "GET"):
            return .eventStream(browsers.connect(id: id, bundleID: request.query["bundleID"].nonEmpty,
                                                 name: request.query["name"].nonEmpty))
        case ("commands", "POST"):
            return postBrowserCommand(id: id, body: request.body)
        case ("commands", _):
            return .methodNotAllowed(allow: ["GET", "POST"])
        case ("sessions", "PUT"):
            return putBrowserSessions(id: id, body: request.body)
        case ("sessions", _):
            return .methodNotAllowed(allow: ["PUT"])
        default:
            return .error(.notFound, code: "not_found", message: "No route for \(request.method) \(request.path)")
        }
    }

    func browserSessionsForAPI() -> [API.BrowserSession] {
        browsers.connected.flatMap { browser in
            browser.sessions.map { session in
                API.BrowserSession(
                    browserId: browser.id, browserBundleId: browser.bundleID, browserName: browser.name,
                    tabId: session.tabID, title: session.title, artist: session.artist, album: session.album,
                    artwork: session.artwork.map { API.Artwork(src: $0.src, sizes: $0.sizes) },
                    state: session.state.rawValue, position: session.position, duration: session.duration,
                    readAt: session.positionDate.map { ($0.timeIntervalSince1970 * 1000).rounded() },
                    isLive: session.isLive, muted: session.muted, canPrevious: session.canPrevious,
                    canNext: session.canNext, canSeek: session.canSeek, url: session.url)
            }
        }
    }

    private func putBrowserSessions(id: String, body: Data) -> HTTPResponse {
        guard let put = try? JSONDecoder().decode(API.PutBrowserSessions.self, from: body) else {
            return .error(.badRequest, code: "invalid_body",
                          message: #"Expected a JSON body like {"sessions": [{"tabId": 1, "title": "…", "state": "playing"}]}"#)
        }
        guard put.sessions.count <= Self.maxBrowserSessions else {
            return .error(.badRequest, code: "too_many_sessions",
                          message: "At most \(Self.maxBrowserSessions) sessions, got \(put.sessions.count)")
        }
        var sessions: [BrowserTabSession] = []
        for session in put.sessions {
            switch Self.tabSession(from: session) {
            case .success(let tab): sessions.append(tab)
            case .failure(let refusal): return .error(.badRequest, code: "invalid_session", message: refusal.text)
            }
        }
        guard Set(sessions.map(\.tabID)).count == sessions.count else {
            return .error(.badRequest, code: "invalid_session", message: "Each tabId at most once")
        }
        do {
            try browsers.update(id: id, sessions: sessions)
        } catch {
            return .error(.conflict, code: "browser_not_connected",
                          message: "Open GET /v1/browsers/\(id)/commands first: sessions belong to a connected browser")
        }
        return HTTPResponse(status: .noContent)
    }

    private func postBrowserCommand(id: String, body: Data) -> HTTPResponse {
        guard let post = try? JSONDecoder().decode(API.PostBrowserCommand.self, from: body) else {
            return .error(.badRequest, code: "invalid_body",
                          message: #"Expected a JSON body like {"tabId": 1, "command": "playPause"} (playPause, previous, next, seek with "position", focus)"#)
        }
        let command: BrowserCommand
        switch post.command {
        case "playPause": command = .playPause
        case "previous": command = .previous
        case "next": command = .next
        case "focus": command = .focus
        case "seek":
            guard let position = post.position, position.isFinite, position >= 0 else {
                return .error(.badRequest, code: "invalid_position",
                              message: "seek needs a position in seconds, 0 or more")
            }
            command = .seek(position)
        default:
            return .error(.badRequest, code: "invalid_command",
                          message: "\"\(post.command)\" is not a command (playPause, previous, next, seek, focus)")
        }
        do {
            try browsers.send(command, tabID: post.tabId, to: id)
        } catch .notConnected {
            return .error(.notFound, code: "browser_not_found", message: "No browser connected with ID \(id)")
        } catch {
            return .error(.notFound, code: "tab_not_found", message: "That browser has no session for tab \(post.tabId)")
        }
        // Accepted, not done: the tab carries it out, and its next session shows the result.
        return HTTPResponse(status: .accepted)
    }

    /// A session from the extension, checked. A value that can't be right is an error, not a guess: the extension is
    /// ours, so it's a bug to report.
    static func tabSession(from put: API.PutBrowserSession) -> Swift.Result<BrowserTabSession, BrowserSessionMessage> {
        guard let state = BrowserTabSession.State(rawValue: put.state) else {
            return .failure(BrowserSessionMessage("tab \(put.tabId): state must be \"playing\" or \"paused\", got \"\(put.state)\""))
        }
        for (name, value) in [("position", put.position), ("duration", put.duration), ("readAt", put.readAt)] {
            if let value, !value.isFinite || value < 0 {
                return .failure(BrowserSessionMessage("tab \(put.tabId): \(name) must be a number, 0 or more"))
            }
        }
        return .success(BrowserTabSession(
            tabID: put.tabId, title: put.title, artist: put.artist ?? "", album: put.album ?? "",
            artwork: (put.artwork ?? []).map { .init(src: $0.src, sizes: $0.sizes) }, state: state,
            position: put.position, duration: put.duration,
            positionDate: put.readAt.map { Date(timeIntervalSince1970: $0 / 1000) },
            isLive: put.isLive ?? false, muted: put.muted ?? false, canPrevious: put.canPrevious ?? false,
            canNext: put.canNext ?? false, canSeek: put.canSeek ?? false, url: put.url))
    }

    /// The host's own ID for the connection: a UUID, but anything short and URL-safe works (curl tests use "test").
    static func isValidBrowserID(_ id: String) -> Bool {
        (1...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}

/// Why a session in `PUT /v1/browsers/{id}/sessions` was refused.
struct BrowserSessionMessage: Error, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
}

private extension Optional where Wrapped == String {
    /// nil for nil and for "": a query parameter given empty means not given.
    var nonEmpty: String? {
        guard let self, !self.isEmpty else { return nil }
        return self
    }
}
