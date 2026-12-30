import AppKit
import Foundation
import Testing
@testable import Arlowe

/// Which other apps' players the panel shows, and the setting that turns them on.
@MainActor
@Suite struct SystemPlayersPanelTests {
    private func player(_ pid: Int32, _ bundleID: String?, parent: String? = nil, playing: Bool = true,
                        duration: TimeInterval? = 100) -> SystemPlayers.Player {
        .init(pid: pid, bundleID: bundleID, parentBundleID: parent, trackID: "t\(pid)", title: "Song", artist: "Artist",
              album: "Album", isPlaying: playing, position: 5, positionDate: 1000, duration: duration, canPrevious: true, canNext: true, canSeek: true)
    }

    /// A model whose bridge is a script with two players: Spotify, which has its own provider, and Podcasts.
    private func makeModel() -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "SystemPlayersPanelTests-\(UUID().uuidString)")
        let line = ["com.spotify.client", "com.apple.podcasts"].enumerated().map { index, bundleID in
            #"{"pid":\#(index + 1),"bundleID":"\#(bundleID)","trackID":"t","title":"T","artist":"","album":"","isPlaying":true,"canPrevious":true,"canNext":true,"canSeek":true}"#
        }.joined(separator: ",")
        let bridge = SystemPlayers(makeProcess: {
            let process = Process()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", "echo '{\"players\":[\(line)]}'; cat > /dev/null"]
            return process
        })
        return AppModel(permission: AudioCapturePermission(preflight: { 0 }),
                        store: RulesStore(fileURL: folder.appending(path: "settings.json")),
                        devices: FakeDeviceMonitor(), processes: FakeProcessMonitor(),
                        backend: FakeBackend(), systemVolume: FakeDeviceVolume(),
                        activeDeviceVolume: FakeDeviceVolume(target: nil, current: nil),
                        accessibility: FakeAccessibility().permission(), keyTap: FakeVolumeKeyTap(),
                        systemPlayers: bridge)
    }

    @Test func appsShownElsewhereAreLeftOut() {
        let shown = SystemPlayers.shown([
            player(1, "com.spotify.client"),
            player(2, "com.apple.podcasts"),
            player(3, "com.google.Chrome.helper", parent: "com.google.Chrome"),
            player(4, "com.apple.WebKit.GPU", parent: "com.apple.Safari"),
            player(5, nil),
        ], excluding: ["com.spotify.client", "com.google.Chrome"])
        #expect(shown.map(\.pid) == [2, 4, 5])
    }

    @Test func playingOnesComeFirst() {
        let shown = SystemPlayers.shown([player(1, "a", playing: false), player(2, "b"), player(3, "c", playing: false),
                                         player(4, "d")], excluding: [])
        #expect(shown.map(\.pid) == [2, 4, 1, 3])
    }

    @Test func aPlayerAsARow() {
        let safari = MediaSession(systemPlayer: player(1, "com.apple.WebKit.GPU", parent: "com.apple.Safari"))
        #expect(safari.bundleID == "com.apple.Safari")  // its icon and name, not the helper's
        #expect(safari.state == .playing)
        #expect(safari.position(at: Date(timeIntervalSince1970: 1010)) == 15)

        let unknownLength = MediaSession(systemPlayer: player(2, "a", playing: false, duration: 0))
        #expect(unknownLength.duration == nil)
        #expect(unknownLength.state == .paused)
    }

    /// Every length with a number in its symbol must be a symbol macOS has, or the button would be empty.
    @Test func skipButtonsShowTheirLength() {
        #expect(NowPlayingRow.skipSymbol("gobackward", seconds: 15) == "gobackward.15")
        #expect(NowPlayingRow.skipSymbol("goforward", seconds: 20) == "goforward")
        for arrow in ["gobackward", "goforward"] {
            for seconds in 1...100 {
                let symbol = NowPlayingRow.skipSymbol(arrow, seconds: TimeInterval(seconds))
                #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
            }
        }
    }

    @Test func offByDefaultAndOpeningThePanelStartsNothing() {
        let model = makeModel()
        #expect(model.store.settings.showSystemPlayers == false)
        model.startSystemPlayersIfOn()
        #expect(model.systemPlayers.state == .stopped)
        #expect(model.shownSystemPlayers.isEmpty)
    }

    @Test func theSwitchStartsAndStopsIt() async throws {
        let model = makeModel()
        try model.setShowSystemPlayers(true)
        #expect(await waitUntil { model.systemPlayers.state == .running })
        #expect(model.shownSystemPlayers.map(\.bundleID) == ["com.apple.podcasts"])
        #expect(RulesStore(fileURL: model.store.fileURL).settings.showSystemPlayers)  // on disk

        // The panel closes and opens again.
        model.systemPlayers.stop()
        model.startSystemPlayersIfOn()
        #expect(await waitUntil { model.systemPlayers.state == .running })

        try model.setShowSystemPlayers(false)
        #expect(model.systemPlayers.state == .stopped)
        #expect(model.shownSystemPlayers.isEmpty)
        #expect(RulesStore(fileURL: model.store.fileURL).settings.showSystemPlayers == false)
    }

    /// Raycast sends the settings it knows, again and again. That must not turn this one off, and can't turn it on.
    @Test func theAPILeavesTheSettingAlone() throws {
        let model = makeModel()
        try model.store.setSettings(Settings(showSystemPlayers: true))
        let body = #"{"showVolumeHUD":false,"showSystemPlayers":false}"#
        var parser = HTTPRequestParser()
        let raw = "PUT /v1/settings HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        guard case .complete(let put) = parser.append(Data(raw.utf8)) else {
            Issue.record("the test's request didn't parse")
            return
        }
        #expect(APIServer(model: model).handle(put).status == .ok)
        #expect(model.store.settings == Settings(showVolumeHUD: false, showSystemPlayers: true))
    }
}
