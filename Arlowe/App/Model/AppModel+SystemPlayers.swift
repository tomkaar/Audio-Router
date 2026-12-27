import Foundation

/// The other apps' players in the panel's Currently Playing section: the setting, when the bridge runs, and which
/// players are shown.
extension AppModel {
    /// The other apps' players to show; none while the setting is off.
    var shownSystemPlayers: [SystemPlayers.Player] {
        guard store.settings.showSystemPlayers else { return [] }
        // Shown elsewhere already: Spotify and Music by their providers, a browser's tabs by its extension.
        let elsewhere = media.providerBundleIDs.union(browsers.connected.compactMap(\.bundleID))
        return SystemPlayers.shown(systemPlayers.players, excluding: elsewhere)
    }

    /// When the panel opens. It closes with `systemPlayers.stop()`, so nothing is read while nobody looks.
    func startSystemPlayersIfOn() {
        if store.settings.showSystemPlayers { systemPlayers.start() }
    }

    /// The panel's switch. Takes effect at once: the panel is open.
    func setShowSystemPlayers(_ show: Bool) throws {
        var updated = store.settings
        updated.showSystemPlayers = show
        try store.setSettings(updated)
        if show { systemPlayers.start() } else { systemPlayers.stop() }
    }
}

extension SystemPlayers {
    /// `players` without the apps in `elsewhere`, playing ones first (as `MediaSessionManager` orders its own).
    nonisolated static func shown(_ players: [Player], excluding elsewhere: Set<String>) -> [Player] {
        let others = players.filter { player in
            ![player.bundleID, player.parentBundleID].contains { $0.map(elsewhere.contains) ?? false }
        }
        return others.filter(\.isPlaying) + others.filter { !$0.isPlaying }
    }
}

extension SystemPlayers.Player {
    /// The app the user knows it by: Safari, not its WebKit helper. nil for a program without a bundle ID.
    var appBundleID: String? { parentBundleID ?? bundleID }
}

extension MediaSession {
    /// Another app's player, for the panel's player row.
    init(systemPlayer player: SystemPlayers.Player) {
        self.init(bundleID: player.appBundleID ?? "", trackID: player.trackID, title: player.title,
                  artist: player.artist, album: player.album, state: player.isPlaying ? .playing : .paused,
                  position: player.position,
                  duration: player.duration.flatMap { $0 > 0 ? $0 : nil },  // some apps say 0 when they don't know
                  positionDate: player.positionDate.map(Date.init(timeIntervalSince1970:)))
    }
}
