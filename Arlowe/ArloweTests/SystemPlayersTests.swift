import AppKit
import Foundation
import Testing
@testable import Arlowe

/// `SystemPlayers` with shell scripts standing in for the bridge, so the tests decide what "plays" and when it breaks.
/// The last test uses the real one.
@MainActor
@Suite struct SystemPlayersTests {
    /// Starts counted, and the processes kept, so tests can look at them.
    @MainActor
    private final class Bridge {
        var scripts: [String]
        private(set) var processes: [Process] = []

        /// The first start runs the first script, and so on; the last one repeats.
        init(_ scripts: String...) { self.scripts = scripts }

        func make() -> Process {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", scripts[min(processes.count, scripts.count - 1)]]
            processes.append(process)
            return process
        }
    }

    private func players(_ bridge: Bridge, stableAfter: Duration = .seconds(30)) -> SystemPlayers {
        SystemPlayers(makeProcess: { bridge.make() }, retryDelay: .milliseconds(10), stableAfter: stableAfter)
    }

    private func line(pid: Int = 1, track: String = "t1", title: String = "Song", playing: Bool = true) -> String {
        """
        echo '{"players":[{"pid":\(pid),"bundleID":"app.test","trackID":"\(track)","title":"\(title)","artist":"A",\
        "album":"","isPlaying":\(playing),"position":5,"positionDate":1000,\
        "canPrevious":false,"canNext":true,"canSeek":true,"skipForward":30}]}';
        """
    }

    private func artworkLine(pid: Int = 1, track: String = "t1") throws -> String {
        let image = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { _ in true }
        let data = try #require(image.tiffRepresentation)
        return #"echo '{"artwork":{"pid":\#(pid),"trackID":"\#(track)","data":"\#(data.base64EncodedString())"}}';"#
    }

    /// Stays alive until its input closes, like the bridge.
    private let wait = "cat > /dev/null"

    @Test func readsPlayersAndEndsTheProcessOnStop() async throws {
        let bridge = Bridge(line() + wait)
        let system = players(bridge)
        #expect(system.state == .stopped)
        system.start()
        system.start()  // no second process
        #expect(system.state == .starting)
        #expect(await waitUntil { system.state == .running })

        let player = try #require(system.players.first)
        #expect(player.bundleID == "app.test")
        #expect(player.parentBundleID == nil)
        #expect(player.title == "Song")
        #expect(player.isPlaying)
        #expect(player.position == 5)
        #expect(player.duration == nil)
        #expect(!player.canPrevious && player.canNext && player.canSeek)
        #expect(player.skipForward == 30 && player.skipBackward == nil)

        system.stop()
        #expect(system.state == .stopped)
        #expect(await waitUntil { !bridge.processes[0].isRunning })
        #expect(bridge.processes.count == 1)
        #expect(system.players.count == 1)  // the last known, for the next time the panel opens
    }

    @Test func artworkBelongsToItsTrack() async throws {
        // The cover stays through a pause, and goes with the next track. One for an unknown track is ignored.
        let bridge = Bridge(line() + (try artworkLine()) + line(playing: false) + "read next;"
            + line(track: "t2") + (try artworkLine(track: "t1")) + line(track: "t2", playing: false) + wait)
        let system = players(bridge)
        system.start()
        #expect(await waitUntil { system.players.first?.isPlaying == false })
        #expect(system.artwork[1] != nil)

        let input = try #require(bridge.processes[0].standardInput as? Pipe)
        try input.fileHandleForWriting.write(contentsOf: Data("\n".utf8))
        #expect(await waitUntil { system.players.first?.trackID == "t2" && system.players.first?.isPlaying == false })
        #expect(system.artwork[1] == nil)
        system.stop()
    }

    @Test func startsAgainWhenTheBridgeEnds() async {
        let bridge = Bridge(line(title: "Before") + "exit 1", line(title: "After") + wait)
        let system = players(bridge)
        system.start()
        #expect(await waitUntil { system.players.first?.title == "After" })
        #expect(system.state == .running)
        #expect(bridge.processes.count == 2)
        system.stop()
    }

    @Test func givesUpAfterRepeatedFailuresUntilTheNextStart() async {
        let bridge = Bridge(line() + "exit 1", "exit 1", "exit 1", line() + wait)
        let system = players(bridge)
        system.start()
        #expect(await waitUntil { system.state == .unavailable })
        #expect(bridge.processes.count == 3)
        #expect(system.players.isEmpty)

        system.start()
        #expect(await waitUntil { system.state == .running })
        system.stop()
    }

    @Test func aBridgeThatRanLongEnoughIsNoFailure() async {
        let bridge = Bridge("exit 0")
        let system = players(bridge, stableAfter: .zero)
        system.start()
        #expect(await waitUntil { bridge.processes.count > 5 })
        #expect(system.state != .unavailable)
        system.stop()
    }

    @Test func aMissingBridgeIsUnavailable() async {
        let system = SystemPlayers(makeProcess: { nil }, retryDelay: .milliseconds(1))
        system.start()
        #expect(await waitUntil { system.state == .unavailable })
    }

    @Test func stoppingAndStartingAtOnceKeepsTheNewOne() async {
        let bridge = Bridge(line() + wait)
        let system = players(bridge)
        system.start()
        #expect(await waitUntil { system.state == .running })
        system.stop()
        system.start()
        #expect(await waitUntil { system.state == .running })
        #expect(await waitUntil { !bridge.processes[0].isRunning })
        #expect(system.state == .running)
        #expect(bridge.processes[1].isRunning)
        system.stop()
    }

    @Test func commandsGoToTheBridgeAsLines() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "SystemPlayersTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let bridge = Bridge(line() + "cat > '\(file.path(percentEncoded: false))'")
        let system = players(bridge)
        system.send(.next, to: 1)  // not started: nowhere to go, and no crash
        system.start()
        #expect(await waitUntil { system.state == .running })

        system.send(.playPause, to: 1)
        system.seek(to: 42.5, in: 1)
        system.seek(to: .nan, in: 1)  // never sent
        system.skip(-15, in: 1)
        system.stop()
        #expect(await waitUntil { !bridge.processes[0].isRunning })
        let sent = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
            try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary)
        }
        #expect(sent == [["pid": 1, "command": "playPause"], ["pid": 1, "command": "seek", "position": 42.5],
                         ["pid": 1, "command": "skip", "seconds": -15]])
    }

    /// The bridge has closed its input but not ended: without care, writing to it would kill the whole app.
    @Test func aCommandToADeafBridgeIsHarmless() async {
        let bridge = Bridge("exec 0<&-;" + line() + "sleep 1")
        let system = players(bridge)
        system.start()
        #expect(await waitUntil { system.state == .running })
        system.send(.next, to: 1)
        #expect(system.state == .running)
        system.stop()
    }

    @Test func brokenLinesAreSkipped() async {
        let bridge = Bridge("echo 'not json';" + line() + wait)
        let system = players(bridge)
        system.start()
        #expect(await waitUntil { system.players.count == 1 })
        system.stop()
    }

    @Test func splitsOnlyAtLineBreaks() {
        let splitter = SystemPlayers.LineSplitter()
        #expect(splitter.append(Data("one\u{2028}st".utf8)).isEmpty)
        #expect(splitter.append(Data("ill\ntwo\nthr".utf8)) == [Data("one\u{2028}still".utf8), Data("two".utf8)])
        #expect(splitter.append(Data("ee\n".utf8)) == [Data("three".utf8)])
    }

    @Test func theRealBridgeAnswers() async {
        let system = SystemPlayers()
        system.start()
        #expect(await waitUntil { system.state == .running })
        system.stop()
    }
}
