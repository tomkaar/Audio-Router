import AppKit
import Observation
import Synchronization

/// What every app on this Mac plays, as macOS's own "Now Playing" knows it: the apps that have no provider of their
/// own (`MediaSessionManager`) and no browser extension (`BrowserSessions`).
///
/// It runs the MediaRemote bridge (`MediaRemoteBridgeProcess`) between `start()` and `stop()`, and keeps the last thing
/// it said. No polling: the bridge prints a line when something changes.
///
/// **If the bridge ends by itself** it's started again after `retryDelay`. If it keeps ending soon after its start,
/// `maxFailures` times in a row, it won't work on this Mac (a macOS update closed the way in, say): `state` becomes
/// `.unavailable` and nothing more is tried until the next `start()`.
///
/// What this can't tell: a macOS that still lets the bridge run but answers "no players" looks like silence.
@MainActor
@Observable
final class SystemPlayers {
    enum State: Equatable, Sendable {
        case stopped
        /// The bridge is started, or about to be again, but hasn't said anything yet.
        case starting
        case running
        /// Given up; see the type's comment.
        case unavailable
    }

    /// One app's player, as the bridge describes it (MediaRemoteBridge/Messages.swift).
    struct Player: Identifiable, Equatable, Sendable, Decodable {
        /// The process that plays. The ID, because two apps can play through helpers with the same bundle ID.
        let pid: Int32
        let bundleID: String?
        /// The app a helper process plays for, e.g. Safari for its WebKit helper.
        let parentBundleID: String?
        let trackID: String
        let title: String
        let artist: String
        let album: String
        let isPlaying: Bool
        /// Seconds into the track at `positionDate`.
        let position: TimeInterval?
        /// Seconds since 1970.
        let positionDate: TimeInterval?
        /// nil when unknown or live.
        let duration: TimeInterval?
        let canPrevious: Bool
        let canNext: Bool
        let canSeek: Bool
        /// How many seconds the app's own skip buttons go; nil if it has none.
        var skipBackward: TimeInterval?
        var skipForward: TimeInterval?

        var id: Int32 { pid }
    }

    /// The app side of the bridge's `Message`: one of the two is set.
    private struct Message: Sendable, Decodable {
        struct Artwork: Decodable {
            let pid: Int32
            let trackID: String
            let data: Data
        }

        let players: [Player]?
        let artwork: Artwork?
    }

    /// The app side of the bridge's `Command`.
    private struct Command: Encodable {
        let pid: Int32
        let command: String
        var position: TimeInterval?
        var seconds: TimeInterval?
    }

    private(set) var state = State.stopped
    /// By process ID, so rows don't jump around. Kept after `stop()`: the panel then opens with the last known players
    /// instead of empty, and the bridge corrects them a moment later.
    private(set) var players: [Player] = []
    /// Covers, by player. Only ever the current track's.
    private(set) var artwork: [Player.ID: NSImage] = [:]

    @ObservationIgnored private let makeProcess: @MainActor () -> Process?
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored private let stableAfter: Duration
    @ObservationIgnored private let maxFailures: Int
    @ObservationIgnored private var running: Task<Void, Never>?
    /// The running bridge's standard input, where commands go.
    @ObservationIgnored private var bridgeInput: FileHandle?
    /// The track each cover belongs to.
    @ObservationIgnored private var artworkTrackIDs: [Player.ID: String] = [:]

    /// - Parameters:
    ///   - makeProcess: the bridge, ready to run; nil if it's missing from the app. Tests give a small script.
    ///   - stableAfter: a bridge that ran this long worked, so its end doesn't count as a failure.
    init(
        makeProcess: @escaping @MainActor () -> Process? = {
            guard let url = MediaRemoteBridgeProcess.libraryURL,
                  FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
            return MediaRemoteBridgeProcess.make(libraryURL: url)
        },
        retryDelay: Duration = .seconds(2),
        stableAfter: Duration = .seconds(30),
        maxFailures: Int = 3
    ) {
        self.makeProcess = makeProcess
        self.retryDelay = retryDelay
        self.stableAfter = stableAfter
        self.maxFailures = maxFailures
    }

    /// Starts the bridge. Does nothing if it's already started.
    func start() {
        guard running == nil else { return }
        state = .starting
        running = Task { [weak self] in await self?.keepRunning() }
    }

    /// Ends the bridge. Not needed when the app quits: the bridge notices that by itself.
    func stop() {
        running?.cancel()
        running = nil
        bridgeInput = nil
        state = .stopped
    }

    // MARK: - Commands

    /// Presses one of a player's buttons. The result comes as a change of that player, like any other.
    func send(_ command: MediaCommand, to player: Player.ID) {
        write(Command(pid: player, command: command.rawValue))
    }

    /// Jumps to `position` seconds into the player's track.
    func seek(to position: TimeInterval, in player: Player.ID) {
        guard position.isFinite else { return }
        write(Command(pid: player, command: "seek", position: max(position, 0)))
    }

    /// Skips `seconds` ahead, or back if negative, as the app's own skip buttons do.
    func skip(_ seconds: TimeInterval, in player: Player.ID) {
        guard seconds.isFinite else { return }
        write(Command(pid: player, command: "skip", seconds: seconds))
    }

    private func write(_ command: Command) {
        guard let bridgeInput else { return }  // it's just being restarted, and the rows are about to go
        do {
            try bridgeInput.write(contentsOf: JSONEncoder().encode(command) + Data("\n".utf8))
        } catch {
            Log.media.error("Couldn't send \(command.command, privacy: .public) to the MediaRemote bridge: \(error, privacy: .public)")
        }
    }

    // MARK: - Running the bridge

    // After every `await` below, `stop()` (and even a new `start()`) may have happened. A cancelled task must then
    // leave without touching anything: the state belongs to the new one.

    private func keepRunning() async {
        var failures = 0
        while failures < maxFailures {
            let started = ContinuousClock.now
            await runOnce()
            guard !Task.isCancelled else { return }

            failures = ContinuousClock.now - started < stableAfter ? failures + 1 : 0
            state = .starting
            update(players: [])  // unknown from here on
            if failures < maxFailures {
                try? await Task.sleep(for: retryDelay)
                guard !Task.isCancelled else { return }
            }
        }
        Log.media.error("MediaRemote bridge failed \(failures) times in a row, giving up")
        state = .unavailable
        running = nil  // so the next `start()` tries again
    }

    /// Runs the bridge until it ends or this task is cancelled.
    private func runOnce() async {
        guard let process = makeProcess() else {
            Log.media.error("MediaRemote bridge is missing from the app")
            return
        }
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        process.terminationHandler = { process in
            Log.media.info("MediaRemote bridge ended, status \(process.terminationStatus)")
        }
        // Reading starts before the process does, so nothing it says can be missed.
        let messages = Self.lines(from: output.fileHandleForReading) { line in
            do {
                return try JSONDecoder().decode(Message.self, from: line)
            } catch {
                Log.media.error("MediaRemote bridge said something unexpected: \(error, privacy: .public)")
                return nil
            }
        }
        let complaints = Self.lines(from: errors.fileHandleForReading) { String(decoding: $0, as: UTF8.self) }
        let logging = Task { for await line in complaints { Log.media.error("MediaRemote bridge: \(line, privacy: .public)") } }

        // Writing to a bridge that has just ended must be an error, not the signal that would end Arlowe too.
        let commands = input.fileHandleForWriting
        _ = fcntl(commands.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            if bridgeInput === commands { bridgeInput = nil }
            try? commands.close()  // this is what tells the bridge to end
        }
        do {
            try process.run()
        } catch {
            Log.media.error("Couldn't start the MediaRemote bridge: \(error, privacy: .public)")
            logging.cancel()
            return
        }
        bridgeInput = commands
        for await message in messages {
            guard !Task.isCancelled else { return }
            handle(message)
        }
    }

    private func handle(_ message: Message) {
        if state != .running { state = .running }
        if let players = message.players { update(players: players) }
        if let new = message.artwork, players.contains(where: { $0.pid == new.pid && $0.trackID == new.trackID }) {
            artwork[new.pid] = NSImage(data: new.data)
            artworkTrackIDs[new.pid] = new.trackID
        }
    }

    private func update(players new: [Player]) {
        // Only assign real changes: every assignment re-renders the panel.
        if new != players { players = new }
        // The old track's cover would be wrong while the new one loads.
        for (pid, trackID) in artworkTrackIDs where !new.contains(where: { $0.pid == pid && $0.trackID == trackID }) {
            artworkTrackIDs[pid] = nil
            artwork[pid] = nil
        }
    }

    // MARK: - Reading lines

    /// The lines `file` delivers until it ends, each turned into a value (nil: skipped) off the main actor: a cover is
    /// a line of a few hundred kilobytes.
    ///
    /// Not `FileHandle.bytes.lines`: that also breaks lines at characters like U+2028, which JSON allows inside a
    /// string, so one odd song title would break the message.
    nonisolated static func lines<Value: Sendable>(
        from file: FileHandle, transform: @escaping @Sendable (Data) -> Value?
    ) -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        let splitter = LineSplitter()
        file.readabilityHandler = { file in
            let chunk = file.availableData
            guard !chunk.isEmpty else {  // the other end is closed
                file.readabilityHandler = nil
                continuation.finish()
                return
            }
            for line in splitter.append(chunk) {
                if let value = transform(line) { continuation.yield(value) }
            }
        }
        return stream
    }

    /// Cuts chunks of data into lines, keeping an unfinished one for the next chunk.
    final class LineSplitter: Sendable {
        private let rest = Mutex(Data())

        func append(_ chunk: Data) -> [Data] {
            rest.withLock { rest in
                var lines: [Data] = []
                var chunk = chunk[...]
                while let end = chunk.firstIndex(of: UInt8(ascii: "\n")) {
                    lines.append(rest + chunk[..<end])
                    rest = Data()
                    chunk = chunk[(end + 1)...]
                }
                rest.append(chunk)
                return lines
            }
        }
    }
}
