import Foundation

/// What one player app is playing, as the panel's "Currently Playing" section shows it. Only playing or paused: a
/// player that is stopped, or not running, has no session.
struct MediaSession: Identifiable, Equatable, Sendable {
    enum State: String, Sendable {
        case playing, paused
    }

    /// The player's bundle ID. One session per player, so it's also the id.
    let bundleID: String
    /// The player's own ID for the track (a Spotify URI, a Music persistent ID). It tells when the track changed, so
    /// the artwork is fetched once per track instead of on every refresh.
    let trackID: String
    let title: String
    let artist: String
    let album: String
    let state: State
    /// Seconds into the track, at `positionDate`.
    let position: TimeInterval?
    /// The track's length in seconds; nil when the player doesn't know it.
    let duration: TimeInterval?
    /// Where the player says the artwork is (Spotify: a web address). nil when the provider reads the image from
    /// the player itself (Music).
    var artworkURL: URL? = nil
    /// When `position` was read. Set by `MediaSessionManager` when it takes the session (providers leave it nil), so
    /// the progress bar can move on between reads.
    var positionDate: Date? = nil

    var id: String { bundleID }

    /// Seconds into the track at `date`: the position read, plus the time since while playing. Kept within the
    /// track's length. nil when the player didn't report a position.
    func position(at date: Date) -> TimeInterval? {
        guard let position else { return nil }
        var now = position
        if state == .playing, let positionDate { now += date.timeIntervalSince(positionDate) }
        return min(max(now, 0), duration ?? .infinity)
    }

    /// This session's position read at `now`, unless it's the same playback as `previous` moved on as expected
    /// (same track, same state, within `tolerance` seconds of where `previous` says it should be by now): then
    /// `previous`'s position and its date are kept.
    ///
    /// Why: a read's position is already a little old by the time it arrives (the script's round trip), so taking
    /// every read would make the bar twitch back and forth. And an unchanged session isn't a change, so the panel
    /// doesn't re-render every second. A seek, a new track, play or pause are real changes and are taken.
    func stamped(at now: Date, previous: MediaSession?, tolerance: TimeInterval = 1.5) -> MediaSession {
        var stamped = self
        stamped.positionDate = now
        guard let previous, previous.trackID == trackID, previous.state == state,
              let position, let expected = previous.position(at: now),
              abs(position - expected) < tolerance
        else { return stamped }
        return MediaSession(bundleID: bundleID, trackID: trackID, title: title, artist: artist, album: album,
                            state: state, position: previous.position, duration: duration, artworkURL: artworkURL,
                            positionDate: previous.positionDate)
    }
}

/// A player's transport buttons.
enum MediaCommand: String, Sendable, CaseIterable {
    case previous, playPause, next
}

/// One player app that Arlowe Audio Router can ask what it's playing, and control. Each is one app's AppleScript;
/// `MediaSessionManager` asks them all.
protocol MediaSessionProvider: Sendable {
    /// The player's bundle ID.
    var bundleID: String { get }

    /// What it's playing; nil when stopped. Only called while the app is running: sending a script to an app that
    /// isn't launches it.
    func session() async throws(AppleScriptError) -> MediaSession?

    /// The artwork of `session`'s track, as image data (PNG, JPEG, …); nil if it has none or it couldn't be read.
    func artwork(for session: MediaSession) async -> Data?

    /// Presses one of the player's buttons. Returns once the player has handled it, so a session read right after
    /// already shows the result.
    func send(_ command: MediaCommand) async throws(AppleScriptError)

    /// Jumps to `position` seconds into the current track. Returns once the player has handled it.
    func seek(to position: TimeInterval) async throws(AppleScriptError)
}

extension MediaSessionProvider {
    /// The script for `command`: `verb` sent to the player, unless it isn't running (it would launch).
    static func commandScript(bundleID: String, verb: String) -> String {
        """
        if application id "\(bundleID)" is not running then return
        tell application id "\(bundleID)"
            with timeout of 3 seconds
                \(verb)
            end timeout
        end tell
        """
    }

    /// `set player position to …`: Spotify and Music both say it this way, in seconds. The number is written into
    /// the script, so it must be a plain one: never negative, never NaN, and with a "." (Swift's description of a
    /// Double always uses one, whatever the locale; so does AppleScript source).
    static func seekScript(bundleID: String, position: TimeInterval) -> String {
        let seconds = position.isFinite ? max(position, 0) : 0
        return commandScript(bundleID: bundleID, verb: "set player position to \(seconds)")
    }
}

extension MediaSession.State {
    /// The player's `player state` as AppleScript gives it as text. Fast forwarding and rewinding count as playing;
    /// stopped (and anything unknown) means no session.
    init?(playerState: String) {
        switch playerState {
        case "playing", "fast forwarding", "rewinding": self = .playing
        case "paused": self = .paused
        default: return nil
        }
    }
}
