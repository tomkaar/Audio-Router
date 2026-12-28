import Foundation

// The browser extension's part of the API (phase 13.2.2), used by the native messaging host (NativeHost.swift):
//
//   GET    /v1/browsers/{id}/commands   Server-Sent Events: `connected`, then one `command` per command for this
//                                       browser. Open = the browser is connected; closed = it and its sessions go.
//                                       Query: bundleID, name (the browser app, as the host found it).
//   PUT    /v1/browsers/{id}/sessions   the browser's tab sessions, the whole list: body {"sessions": [...]}
//   PUT    /v1/browsers/{id}/artwork    response to an artwork-request event with optional base64 image data
//   POST   /v1/browsers/{id}/commands   a command for one tab: body {"tabId", "command", "position"?}
//
// `{id}` is made up by the host (a UUID), one per host process. The sessions show in `/v1/state` as
// `browserSessions`. Their JSON shapes are in Shared/APIModels+Browser.swift.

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
        case ("artwork", "PUT"):
            guard let reply = try? JSONDecoder().decode(BrowserArtwork.Reply.self, from: request.body) else {
                return .error(.badRequest, code: "invalid_body", message: "Expected a browser artwork reply")
            }
            browsers.artwork.receive(reply, browserID: id)
            return HTTPResponse(status: .noContent)
        case ("artwork", _):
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

    /// A sane ceiling for a media duration or playback position, in seconds. A webpage can publish a
    /// `positionState` with `duration: 1e20`, and nothing downstream would catch it before an `Int`
    /// conversion traps the app. 7 days covers any real-world audio/video.
    nonisolated static let maxBrowserSeconds: TimeInterval = 7 * 24 * 60 * 60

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
        for (name, value) in [("position", put.position), ("duration", put.duration)] {
            if let value, value > maxBrowserSeconds {
                return .failure(BrowserSessionMessage("tab \(put.tabId): \(name) must be ≤ \(Int(maxBrowserSeconds)) seconds"))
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
