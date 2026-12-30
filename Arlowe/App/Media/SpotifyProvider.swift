import ArloweCore
import Foundation

/// Spotify, through its AppleScript dictionary (Script Editor › File › Open Dictionary… › Spotify).
///
/// Spotify reports the track's length in milliseconds but the position in seconds. It doesn't hand over the artwork
/// itself, only a web address for it (`artwork url`), which `artwork(for:)` downloads.
struct SpotifyProvider: MediaSessionProvider {
    let bundleID = "com.spotify.client"
    var runner: AppleScriptRunner = .shared

    func session() async throws(AppleScriptError) -> MediaSession? {
        try await runner.run(Self.sessionScript) { Self.parseSession($0.listItems) }
    }

    func artwork(for session: MediaSession) async -> Data? {
        // Only https: the address comes from another app, so don't fetch just anything.
        guard let url = session.artworkURL, url.scheme == "https" else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        } catch {
            Log.media.error("Couldn't download Spotify artwork: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func send(_ command: MediaCommand) async throws(AppleScriptError) {
        try await runner.run(Self.commandScript(command)) { _ in () }
    }

    func seek(to position: TimeInterval) async throws(AppleScriptError) {
        try await runner.run(Self.seekScript(bundleID: bundleID, position: position), cache: false) { _ in () }
    }

    // MARK: - Scripts

    /// `previous track` goes to the previous track, as Spotify's own ⏮ button does (Spotify decides whether that
    /// restarts the current one first).
    static func commandScript(_ command: MediaCommand) -> String {
        switch command {
        case .previous: commandScript(bundleID: "com.spotify.client", verb: "previous track")
        case .playPause: commandScript(bundleID: "com.spotify.client", verb: "playpause")
        case .next: commandScript(bundleID: "com.spotify.client", verb: "next track")
        }
    }

    /// Returns `{state}` when stopped, otherwise
    /// `{state, id, name, artist, album, position (s), duration (ms), artwork url}`.
    /// The `is running` check doesn't launch Spotify; it covers Spotify quitting between our check and this script.
    static let sessionScript = """
        if application id "com.spotify.client" is not running then return {}
        tell application id "com.spotify.client"
            with timeout of 3 seconds
                set playerState to player state as text
                if playerState is "stopped" then return {playerState}
                set t to current track
                return {playerState, id of t, name of t, artist of t, album of t, player position, duration of t, artwork url of t}
            end timeout
        end tell
        """

    /// The script's list, as a session. nil when stopped, not running or not understood.
    static func parseSession(_ items: [NSAppleEventDescriptor]) -> MediaSession? {
        guard items.count >= 8,
              let state = items[0].text.flatMap(MediaSession.State.init(playerState:)),
              let trackID = items[1].text
        else { return nil }
        return MediaSession(
            bundleID: "com.spotify.client",
            trackID: trackID,
            title: items[2].text ?? "",
            artist: items[3].text ?? "",
            album: items[4].text ?? "",
            state: state,
            position: items[5].number,
            duration: items[6].number.map { $0 / 1000 },
            artworkURL: items[7].text.flatMap(URL.init(string:))
        )
    }
}
