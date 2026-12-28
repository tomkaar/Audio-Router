/// What the menu bar panel shows of the browsers' tabs (13.4): one section per browser app, and each tab as a player
/// like Currently Playing's. Pure functions over `BrowserSessions`' values.
enum BrowserPanel {
    /// One tab, with the browser connection it came over (commands go back over that one).
    struct Tab: Identifiable, Equatable, Sendable {
        let browserID: String
        let bundleID: String?
        let session: BrowserTabSession

        var id: String { "\(browserID)#\(session.tabID)" }
    }

    /// One browser app's section: "Google Chrome" with its tabs.
    struct Group: Identifiable, Equatable, Sendable {
        /// The browser's bundle ID, else its name, else the connection: what the section's collapsed state is
        /// remembered by.
        let id: String
        let name: String
        let bundleID: String?
        let tabs: [Tab]
    }

    /// One group per browser app, by bundle ID (two Chrome profiles are two connections of one app, one section).
    /// Groups without tabs are left out: a browser without the extension, or with nothing playing, has no section.
    /// Sections sorted by name, tabs by tab ID, so nothing jumps around as tabs play and pause.
    static func groups(from browsers: [BrowserSessions.Browser]) -> [Group] {
        var byKey: [String: (name: String, bundleID: String?, tabs: [Tab])] = [:]
        for browser in browsers where !browser.sessions.isEmpty {
            let key = browser.bundleID ?? browser.name ?? browser.id
            var group = byKey[key] ?? (browser.name ?? browser.bundleID ?? "Browser", browser.bundleID, [])
            group.tabs += browser.sessions.map { Tab(browserID: browser.id, bundleID: browser.bundleID, session: $0) }
            byKey[key] = group
        }
        return byKey
            .map { key, group in
                Group(id: key, name: group.name, bundleID: group.bundleID,
                      tabs: group.tabs.sorted { ($0.session.tabID, $0.browserID) < ($1.session.tabID, $1.browserID) })
            }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }
}

extension MediaSession {
    /// A tab as a player. Its row draws the browser icon and any cover bytes supplied by Chrome.
    /// The track ID changes with the title so the progress bar can recognize a new track.
    init(browserTab tab: BrowserPanel.Tab) {
        let session = tab.session
        self.init(bundleID: tab.bundleID ?? "", trackID: "\(tab.id)|\(session.title)", title: session.title,
                  artist: session.artist, album: session.album,
                  state: session.state == .playing ? .playing : .paused,
                  position: session.position, duration: session.isLive ? nil : session.duration,
                  artworkURL: nil, positionDate: session.positionDate)
    }
}
