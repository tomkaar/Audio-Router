import AppKit
import ArloweCore
import Observation

/// What the player apps are playing, for the panel's "Currently Playing" section. Asks each provider (Spotify, Music)
/// in turn, but only the ones running: a script sent to an app that isn't running would launch it.
///
/// **Polling, only while the panel is open.** The panel starts it when it opens and stops it when it closes, so
/// Arlowe Audio Router sends no Apple Events at all while you're not looking. Once a second is enough for the progress bar:
/// each session's position is stamped with when it was read (`MediaSession.stamped`), and the bar moves on from
/// there by itself.
///
/// **Artwork** is fetched once per track, when a session's `trackID` changes, never on every refresh.
@MainActor
@Observable
final class MediaSessionManager {
    /// Playing sessions first, then paused ones; within each, in provider order.
    private(set) var sessions: [MediaSession] = []
    /// Each session's artwork, by bundle ID. Missing while it loads, or when the track has none.
    private(set) var artwork: [String: NSImage] = [:]
    /// Running players that macOS won't let us ask (Don't Allow, or off in Automation settings), by bundle ID.
    private(set) var notAllowed: Set<String> = []

    var isPolling: Bool { polling != nil }

    /// The players with a provider of their own.
    var providerBundleIDs: Set<String> { Set(providers.map(\.bundleID)) }

    @ObservationIgnored private let providers: [any MediaSessionProvider]
    @ObservationIgnored private let isRunning: @MainActor (String) -> Bool
    /// The clock positions are stamped with; tests set their own.
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    /// A refresh was asked for while one was running: run once more when it ends.
    @ObservationIgnored private var refreshAgain = false
    /// Which track's artwork we have or are fetching, by bundle ID.
    @ObservationIgnored private var artworkTrackIDs: [String: String] = [:]
    /// Players just seeked: their next reading is taken as is, even a jump small enough to pass for steady playback.
    @ObservationIgnored private var seeked: Set<String> = []
    /// The last error per player, so a failing script logs once, not every second.
    @ObservationIgnored private var lastErrors: [String: AppleScriptError] = [:]

    init(
        providers: [any MediaSessionProvider] = [SpotifyProvider(), MusicProvider()],
        isRunning: @escaping @MainActor (String) -> Bool = {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        },
        now: @escaping @MainActor () -> Date = Date.init
    ) {
        self.providers = providers
        self.isRunning = isRunning
        self.now = now
    }

    /// Refreshes now, then every `interval` until `stopPolling()`. Does nothing if already polling.
    func startPolling(every interval: Duration = .seconds(1)) {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stopPolling() {
        polling?.cancel()
        polling = nil
    }

    /// Presses one of `bundleID`'s buttons, then refreshes at once, so the play/pause icon and the track flip right
    /// away instead of at the next poll. A press macOS doesn't allow shows up through that refresh: Automation is
    /// allowed per app, so the refresh's script is refused too.
    func send(_ command: MediaCommand, to bundleID: String) async {
        guard isRunning(bundleID), let provider = providers.first(where: { $0.bundleID == bundleID }) else { return }
        do {
            try await provider.send(command)
        } catch {
            Log.media.error("\(bundleID, privacy: .public) \(command.rawValue, privacy: .public): \(error, privacy: .public)")
        }
        await refresh()
    }

    /// Jumps `bundleID`'s track to `position` seconds, then refreshes at once so the bar jumps too. That reading is
    /// always taken: a seek of a second would otherwise pass for steady playback (see `MediaSession.stamped`).
    func seek(to position: TimeInterval, in bundleID: String) async {
        guard isRunning(bundleID), let provider = providers.first(where: { $0.bundleID == bundleID }) else { return }
        do {
            try await provider.seek(to: position)
            seeked.insert(bundleID)
        } catch {
            Log.media.error("\(bundleID, privacy: .public) seek: \(error, privacy: .public)")
        }
        await refresh()
    }

    /// Asks every running player what it's playing. Refreshes never overlap: one asked for while another is still
    /// waiting on a slow player runs once, right after it (several such requests still make one), so the result
    /// always reflects the latest button press.
    func refresh() async {
        if isRefreshing {
            refreshAgain = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            refreshAgain = false
            await refreshOnce()
        } while refreshAgain
    }

    private func refreshOnce() async {
        var found: [MediaSession] = []
        var notAllowed = Set<String>()
        for provider in providers where isRunning(provider.bundleID) {
            do {
                if let session = try await provider.session() {
                    let previous = seeked.remove(provider.bundleID) == nil
                        ? sessions.first { $0.bundleID == provider.bundleID }
                        : nil
                    found.append(session.stamped(at: now(), previous: previous))
                }
                lastErrors[provider.bundleID] = nil
            } catch {
                if error.isNotAllowed { notAllowed.insert(provider.bundleID) }
                if lastErrors[provider.bundleID] != error {
                    lastErrors[provider.bundleID] = error
                    Log.media.error("\(provider.bundleID, privacy: .public): \(error, privacy: .public)")
                }
            }
        }

        let ordered = found.filter { $0.state == .playing } + found.filter { $0.state == .paused }
        // Only assign real changes: every assignment re-renders the panel.
        if ordered != sessions { sessions = ordered }
        if notAllowed != self.notAllowed { self.notAllowed = notAllowed }
        updateArtwork()
    }

    /// Fetches the artwork of every session whose track changed, and forgets that of players with no session.
    private func updateArtwork() {
        for session in sessions where artworkTrackIDs[session.bundleID] != session.trackID {
            artworkTrackIDs[session.bundleID] = session.trackID
            artwork[session.bundleID] = nil  // the old track's cover would be wrong while the new one loads
            guard let provider = providers.first(where: { $0.bundleID == session.bundleID }) else { continue }
            Task { [weak self] in
                let data = await provider.artwork(for: session)
                // The track may have changed again while this one loaded.
                guard let self, artworkTrackIDs[session.bundleID] == session.trackID else { return }
                artwork[session.bundleID] = data.flatMap(NSImage.init(data:))
            }
        }

        let current = Set(sessions.map(\.bundleID))
        for bundleID in artworkTrackIDs.keys where !current.contains(bundleID) {
            artworkTrackIDs[bundleID] = nil
            artwork[bundleID] = nil
        }
    }
}
