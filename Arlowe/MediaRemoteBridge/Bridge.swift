import Foundation

/// Follows what every app on this Mac plays and prints it as JSON lines (`Message`), until stdin closes. Lines on
/// stdin are commands for one of those players (`Command`).
///
/// **Why it's a library and not part of the app:** macOS only answers these questions for Apple's own processes
/// (since 15.4). So /usr/bin/perl loads this library and calls `arlowe_bridge_stream`; see `MediaRemoteBridgeProcess`
/// in the app.
///
/// **Why it stops with stdin:** the app holds the other end. When the app quits, or crashes, macOS closes it, so
/// no perl process is ever left behind.
///
/// `@unchecked Sendable`: everything runs on `queue`, including MediaRemote's callbacks.
final class Bridge: @unchecked Sendable {
    /// What one read of all players collects while the answers come in, one by one, on `queue`.
    private final class Reading: @unchecked Sendable {
        var players: [Player] = []
        var artwork: [Int32: Data] = [:]
        var commands: [Int32: Set<UInt32>] = [:]
    }

    private let mediaRemote: MediaRemote
    private let queue = DispatchQueue(label: "com.tommyk.Arlowe.MediaRemoteBridge")
    private let encoder = JSONEncoder()

    private var refreshScheduled = false
    /// Counts reads, so a slow one can't overwrite a newer one's result.
    private var latestReading = 0
    /// What was printed last: only changes are printed.
    private var printedPlayers: [Player]?
    private var printedArtwork: [Int32: Artwork] = [:]
    /// The enabled commands of each player, by pid, as last read.
    private var commands: [Int32: Set<UInt32>] = [:]

    init() throws {
        mediaRemote = try MediaRemote()
    }

    func start() {
        // MediaRemote posts many overlapping notifications per change, with names that differ between macOS versions.
        // So any of them means "read again", and `scheduleRefresh` turns a burst into one read.
        NotificationCenter.default.addObserver(forName: nil, object: nil, queue: nil) { [self] notification in
            guard notification.name.rawValue.contains("kMR") else { return }
            queue.async { self.scheduleRefresh() }
        }
        mediaRemote.register(queue)
        queue.async { self.scheduleRefresh() }
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        queue.asyncAfter(deadline: .now() + .milliseconds(50)) { [self] in
            refreshScheduled = false
            read()
        }
    }

    private func read() {
        latestReading += 1
        let number = latestReading
        mediaRemote.getClients(queue) { [self] clients in
            let reading = Reading()
            let group = DispatchGroup()
            for client in (clients ?? []).map({ $0 as AnyObject }) {
                read(client, into: reading, group: group)
            }
            group.notify(queue: queue) { [self] in
                guard number == latestReading else { return }
                printChanges(reading)
            }
        }
    }

    private func read(_ client: AnyObject, into reading: Reading, group: DispatchGroup) {
        guard let origin = mediaRemote.getLocalOrigin()?.takeUnretainedValue(),
              let path = mediaRemote.createPlayerPath(origin, client, nil)?.takeRetainedValue()
        else { return }
        let index = reading.players.count
        let pid = mediaRemote.clientPID(client)
        reading.players.append(Player(
            pid: pid,
            bundleID: mediaRemote.clientBundleID(client)?.takeUnretainedValue() as String?,
            parentBundleID: Self.parentBundleID(client)
        ))

        group.enter()
        mediaRemote.getInfo(path, true, queue) { info, _ in
            func value<Value>(_ key: String) -> Value? { info?["kMRMediaRemoteNowPlayingInfo" + key] as? Value }
            // JSON has no infinity or NaN; a live stream's length can be either.
            func seconds(_ key: String) -> Double? { (value(key) as Double?).flatMap { $0.isFinite ? $0 : nil } }
            let title = value("Title") ?? "", artist = value("Artist") ?? "", album = value("Album") ?? ""
            reading.players[index].trackID = [title, artist, album].joined(separator: "\u{1F}")
            reading.players[index].title = title
            reading.players[index].artist = artist
            reading.players[index].album = album
            reading.players[index].position = seconds("ElapsedTime")
            reading.players[index].positionDate = (value("Timestamp") as Date?)?.timeIntervalSince1970
            reading.players[index].duration = seconds("Duration")
            reading.artwork[pid] = value("ArtworkData")
            group.leave()
        }
        group.enter()
        mediaRemote.getPlaybackState(path, queue) { state in
            reading.players[index].isPlaying = state == 1  // 1: playing, 2: paused, 3: stopped
            group.leave()
        }
        group.enter()
        mediaRemote.getCommands(path, queue) { [self] infos in
            let enabled = (infos ?? []).map { $0 as AnyObject }.filter { mediaRemote.commandIsEnabled($0).boolValue }
            let commands = Set(enabled.map(mediaRemote.commandID))
            reading.commands[pid] = commands
            reading.players[index].canPrevious = commands.contains(CommandID.previous)
            reading.players[index].canNext = commands.contains(CommandID.next)
            reading.players[index].canSeek = commands.contains(CommandID.seek)
            for info in enabled {
                switch mediaRemote.commandID(info) {
                case CommandID.skipBackward: reading.players[index].skipBackward = skipLength(info)
                case CommandID.skipForward: reading.players[index].skipForward = skipLength(info)
                default: break
                }
            }
            group.leave()
        }
    }

    /// How many seconds a skip command goes, as the app says; 15 if it doesn't.
    private func skipLength(_ info: AnyObject) -> Double {
        let key = "kMRMediaRemoteCommandInfoPreferredIntervalsKey" as CFString
        let lengths = mediaRemote.copyCommandValue(info, key)?.takeRetainedValue() as? [Double]
        return lengths?.first { $0.isFinite && $0 > 0 } ?? 15
    }

    private func printChanges(_ reading: Reading) {
        commands = reading.commands
        // Without a title there's nothing to show: an app that is open but hasn't played anything yet.
        // Sorted, because MediaRemote's order changes with who played last.
        let players = reading.players.filter { !$0.title.isEmpty }.sorted { $0.pid < $1.pid }
        if players != printedPlayers {
            printedPlayers = players
            printLine(Message(players: players))
        }
        // No data means "not loaded yet" as often as "has none", so it never clears a cover: a new track does.
        for player in players {
            guard let data = reading.artwork[player.pid], !data.isEmpty else { continue }
            let artwork = Artwork(pid: player.pid, trackID: player.trackID, data: data)
            if artwork != printedArtwork[player.pid] {
                printedArtwork[player.pid] = artwork
                printLine(Message(artwork: artwork))
            }
        }
        let pids = Set(players.map(\.pid))
        printedArtwork = printedArtwork.filter { pids.contains($0.key) }
    }

    private func printLine(_ message: Message) {
        do {
            // The encoder escapes line breaks inside strings, so a message is always one line.
            try FileHandle.standardOutput.write(contentsOf: encoder.encode(message) + Data("\n".utf8))
        } catch {
            exit(0)  // nobody reads any more
        }
    }

    // MARK: - Commands

    /// Sends one line of input to its player. What came of it shows as a change of that player, like any other; only
    /// failures are reported, on stderr.
    func handle(_ line: String) {
        queue.async { [self] in
            guard let command = try? JSONDecoder().decode(Command.self, from: Data(line.utf8)) else {
                return complain("not a command: \(line)")
            }
            let isPlaying = printedPlayers?.first { $0.pid == command.pid }?.isPlaying ?? false
            var options: NSDictionary?
            let id: UInt32
            switch command.command {
            case .previous: id = CommandID.previous
            case .next: id = CommandID.next
            case .playPause:
                // Some apps only take the two separate ones.
                let canToggle = commands[command.pid]?.contains(CommandID.togglePlayPause) ?? true
                id = canToggle ? CommandID.togglePlayPause : isPlaying ? CommandID.pause : CommandID.play
            case .seek:
                guard let position = command.position else { return complain("a seek without a position") }
                options = ["kMRMediaRemoteOptionPlaybackPosition": max(position, 0)]
                id = CommandID.seek
            case .skip:
                guard let seconds = command.seconds else { return complain("a skip without seconds") }
                options = ["kMRMediaRemoteOptionSkipInterval": abs(seconds)]
                id = seconds < 0 ? CommandID.skipBackward : CommandID.skipForward
            }
            send(id, options: options, to: command.pid)
        }
    }

    /// To that player only. MediaRemote's simpler functions send to whichever app it counts as the current one.
    private func send(_ id: UInt32, options: NSDictionary?, to pid: Int32) {
        mediaRemote.getClients(queue) { [self] clients in
            guard let client = (clients ?? []).map({ $0 as AnyObject }).first(where: { mediaRemote.clientPID($0) == pid }),
                  let origin = mediaRemote.getLocalOrigin()?.takeUnretainedValue(),
                  let path = mediaRemote.createPlayerPath(origin, client, nil)?.takeRetainedValue()
            else { return complain("command \(id): no player with pid \(pid)") }
            let sent = mediaRemote.sendCommand(id, options, path, 0, queue) { [self] error, statuses in
                let statuses = (statuses ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                if error != 0 || statuses.contains(where: { $0 != 0 }) {
                    complain("command \(id) to pid \(pid) failed: error \(error), statuses \(statuses)")
                }
            }
            if !sent.boolValue { complain("command \(id) to pid \(pid) wasn't sent") }
        }
    }

    private func complain(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    /// A property of the private MRClient class, so it's asked for by name, and only if it's there.
    private static func parentBundleID(_ client: AnyObject) -> String? {
        let name = "parentApplicationBundleIdentifier"
        guard let client = client as? NSObject, client.responds(to: Selector((name))) else { return nil }
        return client.value(forKey: name) as? String
    }
}

/// What perl calls. Never returns: the process ends when stdin closes, or with status 1 if this macOS version doesn't
/// have a function the bridge needs.
@_cdecl("arlowe_bridge_stream")
public func streamPlayers() {
    let bridge: Bridge
    do {
        bridge = try Bridge()
    } catch {
        FileHandle.standardError.write(Data("MediaRemote is not usable: \(error)\n".utf8))
        exit(1)
    }
    bridge.start()
    Thread.detachNewThread {
        while let line = readLine() { bridge.handle(line) }
        exit(0)
    }
    dispatchMain()
}
