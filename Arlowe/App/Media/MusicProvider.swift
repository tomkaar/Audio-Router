import ArloweCore
import Foundation

/// Apple's Music app, through its AppleScript dictionary (Script Editor › File › Open Dictionary… › Music).
///
/// Position and length are both in seconds. The artwork comes straight from Music as image data, no download.
/// Radio streams have no `current track` and aren't shown yet.
struct MusicProvider: MediaSessionProvider {
    let bundleID = "com.apple.Music"
    var runner: AppleScriptRunner = .shared

    func session() async throws(AppleScriptError) -> MediaSession? {
        try await runner.run(Self.sessionScript) { Self.parseSession($0.listItems) }
    }

    func artwork(for session: MediaSession) async -> Data? {
        do {
            return try await runner.run(Self.artworkScript) { $0.isMissingValue ? nil : $0.data }
        } catch {
            Log.media.error("Couldn't read Music artwork: \(error, privacy: .public)")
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

    /// ⏮ is `back track`, like Music's own button and the keyboard's ⏮ key: back to the start of the track, or to
    /// the previous one when already at the start. (`previous track` would always skip.)
    static func commandScript(_ command: MediaCommand) -> String {
        switch command {
        case .previous: commandScript(bundleID: "com.apple.Music", verb: "back track")
        case .playPause: commandScript(bundleID: "com.apple.Music", verb: "playpause")
        case .next: commandScript(bundleID: "com.apple.Music", verb: "next track")
        }
    }

    /// Returns `{state}` when stopped or playing a stream, otherwise
    /// `{state, persistent ID, name, artist, album, position (s), duration (s)}`.
    static let sessionScript = """
        if application id "com.apple.Music" is not running then return {}
        tell application id "com.apple.Music"
            with timeout of 3 seconds
                set playerState to player state as text
                if playerState is "stopped" then return {playerState}
                try
                    set t to current track
                    return {playerState, persistent ID of t, name of t, artist of t, album of t, player position, duration of t}
                on error
                    return {playerState}
                end try
            end timeout
        end tell
        """

    /// The current track's first artwork as the image file's bytes (`raw data`), or `missing value`.
    static let artworkScript = """
        if application id "com.apple.Music" is not running then return missing value
        tell application id "com.apple.Music"
            with timeout of 3 seconds
                try
                    return raw data of artwork 1 of current track
                on error
                    return missing value
                end try
            end timeout
        end tell
        """

    /// The script's list, as a session. nil when stopped, streaming, not running or not understood.
    static func parseSession(_ items: [NSAppleEventDescriptor]) -> MediaSession? {
        guard items.count >= 7,
              let state = items[0].text.flatMap(MediaSession.State.init(playerState:)),
              let trackID = items[1].text
        else { return nil }
        return MediaSession(
            bundleID: "com.apple.Music",
            trackID: trackID,
            title: items[2].text ?? "",
            artist: items[3].text ?? "",
            album: items[4].text ?? "",
            state: state,
            position: items[5].number,
            duration: items[6].number
        )
    }
}
