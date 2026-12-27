import AppKit
import Foundation
import Testing
@testable import Arlowe

/// Reading the players' script results, and `MediaSessionManager` with fake players. Nothing here talks to Spotify
/// or Music: a test must never launch or control a real player.
struct MediaSessionParsingTests {
    /// An AppleScript list, as the player scripts return it.
    private func list(_ items: NSAppleEventDescriptor...) -> [NSAppleEventDescriptor] {
        let list = NSAppleEventDescriptor.list()
        for item in items { list.insert(item, at: 0) }  // 0 appends
        return list.listItems
    }

    private func text(_ value: String) -> NSAppleEventDescriptor { NSAppleEventDescriptor(string: value) }
    private func number(_ value: Double) -> NSAppleEventDescriptor { NSAppleEventDescriptor(double: value) }
    private var missingValue: NSAppleEventDescriptor { NSAppleEventDescriptor(typeCode: 0x6D73_6E67) }

    @Test func spotifyPlaying() {
        let session = SpotifyProvider.parseSession(list(
            text("playing"), text("spotify:track:1"), text("Song"), text("Artist"), text("Album"),
            number(12.5), NSAppleEventDescriptor(int32: 200_000), text("https://i.scdn.co/image/abc")
        ))
        #expect(session == MediaSession(bundleID: "com.spotify.client", trackID: "spotify:track:1", title: "Song",
                                        artist: "Artist", album: "Album", state: .playing, position: 12.5,
                                        duration: 200, artworkURL: URL(string: "https://i.scdn.co/image/abc")))
    }

    @Test func spotifyStoppedOrNotRunningHasNoSession() {
        #expect(SpotifyProvider.parseSession(list(text("stopped"))) == nil)
        #expect(SpotifyProvider.parseSession([]) == nil)
    }

    @Test func musicPaused() {
        let session = MusicProvider.parseSession(list(
            text("paused"), text("ABC123"), text("Song"), text("Artist"), text("Album"), number(30), number(181.5)
        ))
        #expect(session?.state == .paused)
        #expect(session?.trackID == "ABC123")
        #expect(session?.duration == 181.5)
        #expect(session?.artworkURL == nil)
    }

    @Test func musicMissingValuesBecomeNil() {
        let session = MusicProvider.parseSession(list(
            text("fast forwarding"), text("ABC123"), text("Song"), missingValue, text(""), number(3), missingValue
        ))
        #expect(session?.state == .playing)  // fast forwarding counts as playing
        #expect(session?.artist == "")
        #expect(session?.duration == nil)
    }

    @Test func musicStreamHasNoSession() {
        #expect(MusicProvider.parseSession(list(text("playing"))) == nil)
    }

    /// The position goes into the script's source: always a plain number with a ".".
    @Test func seekScriptNumber() {
        #expect(SpotifyProvider.seekScript(bundleID: "com.spotify.client", position: 83.25)
            .contains("set player position to 83.25\n"))
        #expect(MusicProvider.seekScript(bundleID: "com.apple.Music", position: -4).contains("set player position to 0.0\n"))
        #expect(MusicProvider.seekScript(bundleID: "com.apple.Music", position: .nan).contains("set player position to 0.0\n"))
        #expect(SpotifyProvider.seekScript(bundleID: "com.spotify.client", position: 1)
            .hasPrefix(#"if application id "com.spotify.client" is not running then return"#))
    }

    @Test func numbersStoredAsTextAreRead() {
        #expect(text("12.5").number == 12.5)
        #expect(missingValue.number == nil)
        #expect(missingValue.text == nil)
    }
}

/// The progress bar's arithmetic: where playback is between reads, which reads are taken, how times are shown.
struct MediaProgressTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    private func session(track: String = "t1", _ state: MediaSession.State = .playing, at position: Double?,
                         duration: Double? = 100, read date: Date? = nil) -> MediaSession {
        MediaSession(bundleID: "com.spotify.client", trackID: track, title: "", artist: "", album: "", state: state,
                     position: position, duration: duration, positionDate: date)
    }

    @Test func playingMovesOnFromTheRead() {
        let playing = session(at: 10, read: t0)
        #expect(playing.position(at: t0.addingTimeInterval(2.5)) == 12.5)
    }

    @Test func pausedStandsStill() {
        let paused = session(.paused, at: 10, read: t0)
        #expect(paused.position(at: t0.addingTimeInterval(30)) == 10)
    }

    @Test func positionStaysWithinTheTrack() {
        #expect(session(at: 99, read: t0).position(at: t0.addingTimeInterval(5)) == 100)
        #expect(session(at: 10, duration: nil, read: t0).position(at: t0.addingTimeInterval(5)) == 15)
        #expect(session(at: nil, read: t0).position(at: t0) == nil)
    }

    @Test func firstReadIsStamped() {
        #expect(session(at: 10).stamped(at: t0, previous: nil).positionDate == t0)
    }

    /// Reads of the same playback keep the earlier stamp, so the session doesn't change (and the bar doesn't twitch).
    @Test func readOnScheduleKeepsThePreviousStamp() {
        let previous = session(at: 10, read: t0)
        let read = session(at: 10.9, duration: 100).stamped(at: t0.addingTimeInterval(1), previous: previous)
        #expect(read == previous)
    }

    @Test func seekIsTaken() {
        let previous = session(at: 10, read: t0)
        let now = t0.addingTimeInterval(1)
        let read = session(at: 60).stamped(at: now, previous: previous)
        #expect(read.position == 60)
        #expect(read.positionDate == now)
    }

    @Test func newTrackOrPauseIsTaken() {
        let previous = session(at: 10, read: t0)
        let now = t0.addingTimeInterval(1)
        #expect(session(track: "t2", at: 11).stamped(at: now, previous: previous).positionDate == now)
        let paused = session(.paused, at: 11).stamped(at: now, previous: previous)
        #expect(paused.state == .paused)
        #expect(paused.positionDate == now)
    }

    @Test func clickOnTheBar() {
        #expect(NowPlayingSection.seekFraction(x: 50, width: 200) == 0.25)
        #expect(NowPlayingSection.seekFraction(x: -3, width: 200) == 0)   // the rounded left end
        #expect(NowPlayingSection.seekFraction(x: 204, width: 200) == 1)
        #expect(NowPlayingSection.seekFraction(x: 10, width: 0) == 0)
    }

    @Test func timeFormat() {
        #expect(NowPlayingSection.formatTime(0) == "0:00")
        #expect(NowPlayingSection.formatTime(7.9) == "0:07")  // rounded down: 8 s haven't passed yet
        #expect(NowPlayingSection.formatTime(225) == "3:45")
        #expect(NowPlayingSection.formatTime(3729) == "1:02:09")
        #expect(NowPlayingSection.formatTime(-3) == "0:00")
    }

    @Test func timeFormatDoesNotTrapOnHugeOrNonFiniteValues() {
        // The scanner's CWE-681 case: a webpage publishes a finite but huge duration via MediaSession, which
        // the extension forwards. Without clamping, Int(1e20) traps and terminates the app.
        #expect(NowPlayingSection.formatTime(1e20) == "99:59:59")
        #expect(NowPlayingSection.formatTime(.greatestFiniteMagnitude) == "99:59:59")
        #expect(NowPlayingSection.formatTime(.infinity) == "0:00")
        #expect(NowPlayingSection.formatTime(-.infinity) == "0:00")
        #expect(NowPlayingSection.formatTime(.nan) == "0:00")
        #expect(NowPlayingSection.formatTime(359_999) == "99:59:59")           // exact cap
        #expect(NowPlayingSection.formatTime(360_000) == "99:59:59")           // one over, clamped
    }
}

/// A player that answers from what the test sets. An actor: the manager calls it off the main actor.
actor FakeMediaProvider: MediaSessionProvider {
    nonisolated let bundleID: String
    private var result: Result<MediaSession?, AppleScriptError> = .success(nil)
    private(set) var sessionCalls = 0
    private(set) var artworkRequests: [String] = []
    private(set) var commands: [MediaCommand] = []
    private(set) var seeks: [TimeInterval] = []
    /// What `send` throws, if anything.
    private var commandError: AppleScriptError?
    /// How long `session()` takes, to test refreshes asked for while one is running.
    private var delay: Duration?

    init(bundleID: String) { self.bundleID = bundleID }

    func set(_ result: Result<MediaSession?, AppleScriptError>) { self.result = result }
    func failCommands(with error: AppleScriptError) { commandError = error }
    func setDelay(_ delay: Duration) { self.delay = delay }

    func session() async throws(AppleScriptError) -> MediaSession? {
        sessionCalls += 1
        let answer = result  // what the player says now; the delay is the answer travelling back
        if let delay { try? await Task.sleep(for: delay) }
        return try answer.get()
    }

    /// Records the seek and moves the playing session there, as a real player does.
    func seek(to position: TimeInterval) async throws(AppleScriptError) {
        if let commandError { throw commandError }
        seeks.append(position)
        if case .success(let session?) = result {
            result = .success(MediaSession(bundleID: session.bundleID, trackID: session.trackID, title: session.title,
                                           artist: session.artist, album: session.album, state: session.state,
                                           position: position, duration: session.duration))
        }
    }

    /// Records the press; play/pause flips the state, as a real player does.
    func send(_ command: MediaCommand) async throws(AppleScriptError) {
        if let commandError { throw commandError }
        commands.append(command)
        if command == .playPause, case .success(let session?) = result {
            result = .success(session.with(state: session.state == .playing ? .paused : .playing))
        }
    }

    func artwork(for session: MediaSession) async -> Data? {
        artworkRequests.append(session.trackID)
        return Self.onePixelPNG
    }

    /// A real image (an empty `NSImage` has no pixels to encode).
    static let onePixelPNG = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
                                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
        .representation(using: .png, properties: [:])
}

@MainActor
struct MediaSessionManagerTests {
    let spotify = FakeMediaProvider(bundleID: "com.spotify.client")
    let music = FakeMediaProvider(bundleID: "com.apple.Music")

    private func manager(running: Set<String>) -> MediaSessionManager {
        MediaSessionManager(providers: [spotify, music], isRunning: { running.contains($0) })
    }

    private func session(_ bundleID: String, track: String = "t1", _ state: MediaSession.State = .playing) -> MediaSession {
        MediaSession(bundleID: bundleID, trackID: track, title: "Song", artist: "Artist", album: "Album",
                     state: state, position: 0, duration: 100)
    }

    @Test func playersThatArentRunningAreNeverAsked() async {
        await spotify.set(.success(session("com.spotify.client")))
        let media = manager(running: [])
        await media.refresh()
        #expect(media.sessions.isEmpty)
        #expect(await spotify.sessionCalls == 0)  // asking would launch Spotify
    }

    @Test func playingComesBeforePaused() async {
        await spotify.set(.success(session("com.spotify.client", .paused)))
        await music.set(.success(session("com.apple.Music", .playing)))
        let media = manager(running: ["com.spotify.client", "com.apple.Music"])
        await media.refresh()
        #expect(media.sessions.map(\.bundleID) == ["com.apple.Music", "com.spotify.client"])
    }

    @Test func stoppedPlayerDisappears() async {
        await spotify.set(.success(session("com.spotify.client")))
        let media = manager(running: ["com.spotify.client"])
        await media.refresh()
        #expect(media.sessions.count == 1)
        await spotify.set(.success(nil))
        await media.refresh()
        #expect(media.sessions.isEmpty)
    }

    @Test func notAllowedIsReported() async {
        await spotify.set(.failure(AppleScriptError(number: -1743, message: "Not authorized")))
        await music.set(.failure(AppleScriptError(number: -1728, message: "Can't get current track")))
        let media = manager(running: ["com.spotify.client", "com.apple.Music"])
        await media.refresh()
        #expect(media.notAllowed == ["com.spotify.client"])  // only -1743; other errors just hide the player
        #expect(media.sessions.isEmpty)
    }

    @Test func artworkIsFetchedOncePerTrack() async {
        await spotify.set(.success(session("com.spotify.client", track: "t1")))
        let media = manager(running: ["com.spotify.client"])
        await media.refresh()
        await media.refresh()
        #expect(await waitUntil { media.artwork["com.spotify.client"] != nil })
        #expect(await spotify.artworkRequests == ["t1"])

        await spotify.set(.success(session("com.spotify.client", track: "t2")))
        await media.refresh()
        #expect(await waitUntilAsync { await spotify.artworkRequests == ["t1", "t2"] })
    }

    @Test func artworkIsDroppedWhenThePlayerStops() async {
        await spotify.set(.success(session("com.spotify.client")))
        let media = manager(running: ["com.spotify.client"])
        await media.refresh()
        #expect(await waitUntil { media.artwork["com.spotify.client"] != nil })
        await spotify.set(.success(nil))
        await media.refresh()
        #expect(media.artwork.isEmpty)
    }

    @Test func buttonPressRefreshesAtOnce() async {
        await spotify.set(.success(session("com.spotify.client", .playing)))
        let media = manager(running: ["com.spotify.client"])
        await media.refresh()
        await media.send(.playPause, to: "com.spotify.client")
        #expect(await spotify.commands == [.playPause])
        #expect(media.sessions.first?.state == .paused)  // no waiting for the next poll
    }

    @Test func buttonsGoToTheRightPlayer() async {
        await spotify.set(.success(session("com.spotify.client")))
        await music.set(.success(session("com.apple.Music")))
        let media = manager(running: ["com.spotify.client", "com.apple.Music"])
        await media.send(.next, to: "com.apple.Music")
        await media.send(.previous, to: "com.apple.Music")
        #expect(await music.commands == [.next, .previous])
        #expect(await spotify.commands.isEmpty)
    }

    @Test func buttonForAPlayerThatQuitIsIgnored() async {
        let media = manager(running: [])
        await media.send(.playPause, to: "com.spotify.client")
        #expect(await spotify.commands.isEmpty)  // sending would launch it
    }

    /// Automation is per app: when presses are refused, so are reads.
    @Test func buttonNotAllowedIsReported() async {
        let refused = AppleScriptError(number: -1743, message: "Not authorized")
        await spotify.failCommands(with: refused)
        await spotify.set(.failure(refused))
        let media = manager(running: ["com.spotify.client"])
        await media.send(.next, to: "com.spotify.client")
        #expect(media.notAllowed == ["com.spotify.client"])
    }

    /// A press during a slow refresh: that refresh answers with the old state, so the manager must ask once more.
    @Test func refreshAskedForDuringARefreshRunsAfterIt() async {
        await spotify.set(.success(session("com.spotify.client", .playing)))
        await spotify.setDelay(.milliseconds(100))
        let media = manager(running: ["com.spotify.client"])
        let slow = Task { await media.refresh() }
        #expect(await waitUntilAsync { await spotify.sessionCalls == 1 })  // the slow one has its (old) answer
        await spotify.set(.success(session("com.spotify.client", .paused)))
        await media.refresh()  // returns at once: one is running
        await slow.value
        #expect(await spotify.sessionCalls == 2)
        #expect(media.sessions.first?.state == .paused)
    }

    /// Steady playback, read every second: the session stays the same object-for-object, so the panel doesn't
    /// re-render; the bar moves on by itself.
    @Test func steadyPlaybackLeavesTheSessionUnchanged() async {
        var clock = Date(timeIntervalSinceReferenceDate: 1_000)
        let media = MediaSessionManager(providers: [spotify], isRunning: { _ in true }, now: { clock })
        await spotify.set(.success(session("com.spotify.client")))  // position 0
        await media.refresh()
        let first = media.sessions

        clock += 1
        await spotify.set(.success(MediaSession(bundleID: "com.spotify.client", trackID: "t1", title: "Song",
                                                artist: "Artist", album: "Album", state: .playing, position: 1.05,
                                                duration: 100)))
        await media.refresh()
        #expect(media.sessions == first)
        #expect(media.sessions.first?.position(at: clock) == 1)
    }

    @Test func seekJumpsTheBarAtOnce() async {
        let clock = Date(timeIntervalSinceReferenceDate: 1_000)
        let media = MediaSessionManager(providers: [spotify], isRunning: { _ in true }, now: { clock })
        await spotify.set(.success(session("com.spotify.client")))  // at 0
        await media.refresh()
        await media.seek(to: 60, in: "com.spotify.client")
        #expect(await spotify.seeks == [60])
        #expect(media.sessions.first?.position(at: clock) == 60)
    }

    /// Half a second would pass for steady playback; right after a seek the reading is taken anyway.
    @Test func smallSeekIsTakenToo() async {
        let clock = Date(timeIntervalSinceReferenceDate: 1_000)
        let media = MediaSessionManager(providers: [spotify], isRunning: { _ in true }, now: { clock })
        await spotify.set(.success(session("com.spotify.client")))
        await media.refresh()
        await media.seek(to: 0.5, in: "com.spotify.client")
        #expect(media.sessions.first?.position(at: clock) == 0.5)
    }

    @Test func seekForAPlayerThatQuitIsIgnored() async {
        let media = manager(running: [])
        await media.seek(to: 10, in: "com.spotify.client")
        #expect(await spotify.seeks.isEmpty)
    }

    @Test func pollingStartsAndStops() async {
        await spotify.set(.success(session("com.spotify.client")))
        let media = manager(running: ["com.spotify.client"])
        media.startPolling(every: .milliseconds(20))
        #expect(media.isPolling)
        #expect(await waitUntil { media.sessions.count == 1 })
        media.stopPolling()
        #expect(!media.isPolling)
    }
}

extension MediaSession {
    func with(state: State) -> MediaSession {
        MediaSession(bundleID: bundleID, trackID: trackID, title: title, artist: artist, album: album, state: state,
                     position: position, duration: duration, artworkURL: artworkURL)
    }
}

/// `waitUntil` for a condition that has to await (an actor's state).
@MainActor
private func waitUntilAsync(timeout: Duration = .seconds(10), _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while await !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}
