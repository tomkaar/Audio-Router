import ArloweContracts
import Foundation
import Testing

struct TableTests {
    @Test func columnsAlignAndTheLastIsNotPadded() {
        let table = Table(header: ["APP", "STATE"], rows: [
            [.init("Spotify"), .init("playing")],
            [.init("Music"), .init("not running")],
        ])
        #expect(table.render(.plain) == [
            "APP      STATE",
            "Spotify  playing",
            "Music    not running",
        ])
    }

    @Test func colourDoesntShiftColumns() {
        let table = Table(header: ["A", "B"], rows: [[.init("x", .bold), .init("y")]])
        let lines = table.render(Style(colors: true, symbols: true))
        #expect(lines[1] == "\u{1B}[1mx\u{1B}[0m  y")
    }
}

struct StyleTests {
    @Test func plainHasNoEscapesAndASCIISymbols() {
        #expect(Style.plain.paint("x", .red) == "x")
        #expect([Style.plain.none, Style.plain.arrow, Style.plain.separator, Style.plain.playing]
            == ["-", "->", "; ", "playing"])
    }

    @Test func noColorKeepsSymbols() {
        let style = Style(colors: false, symbols: true)
        #expect(style.paint("x", .red) == "x")
        #expect(style.playing == "▶ playing")
    }
}

struct TerminalTextTests {
    @Test func controlScalarsBecomeVisibleText() {
        let text = "Café 🎧\u{1B}\n\u{7F}\u{9B}\u{2028}"
        #expect(Terminal.escaped(text) == #"Café 🎧\u{1B}\u{A}\u{7F}\u{9B}\u{2028}"#)
    }
}

struct LevelTextTests {
    @Test func levels() {
        #expect(LevelText.percent(0.455) == "46%")
        #expect(LevelText.device(volume: 0.3, muted: false, style: .plain) == "30%")
        #expect(LevelText.device(volume: 0.3, muted: true, style: .plain) == "muted")
        #expect(LevelText.device(volume: nil, muted: nil, style: .plain) == "-")
    }

    @Test func destinations() {
        #expect(LevelText.destination(.fixture("AirPods Pro", volume: 0.8)) == "AirPods Pro 80%")
        #expect(LevelText.destination(.fixture("MacBook Pro Speakers", followsDefault: true, muted: true))
            == "default (MacBook Pro Speakers) muted")
        #expect(LevelText.destination(.fixture(nil, followsDefault: true)) == "default 100%")
        #expect(LevelText.destination(.fixture("EarPods", status: "device-missing")) == "EarPods 100% (device missing)")
        #expect(LevelText.destination(.fixture("EarPods", status: "error", error: "tap failed"))
            == "EarPods 100% (error: tap failed)")
    }
}

struct StatusViewTests {
    let state = API.State.fixture(
        version: "0.5.0",
        devices: [.fixture("MacBook Pro Speakers", isDefault: true)],
        apps: [.fixture("Spotify", "com.spotify.client", playing: true), .fixture("heard", "com.apple.heard")],
        rules: [
            .fixture("com.spotify.client", appName: "Spotify",
                     destinations: [.fixture("AirPods Pro", volume: 0.8), .fixture("Desk Speakers", volume: 0.4)]),
            .fixture("com.apple.Music", appName: "Music",
                     destinations: [.fixture("MacBook Pro Speakers", followsDefault: true, muted: true)]),
        ],
        systemVolume: API.SystemVolume(deviceUID: "MacBook Pro Speakers", deviceName: "MacBook Pro Speakers",
                                       volume: 0.45, muted: false),
        inputDevices: [.fixture("MacBook Pro Microphone", isDefault: true, volume: 0.8)]
    )

    @Test func onePlainScreen() {
        #expect(StatusView.lines(state, cliVersion: "0.5.0", style: .plain) == [
            "Arlowe Audio Router 0.5.0; permission granted",
            "Output   MacBook Pro Speakers 45%",
            "Input    MacBook Pro Microphone 80%",
            "Routed   Music -> default (MacBook Pro Speakers) muted; not running",
            "         Spotify -> AirPods Pro 80%, Desk Speakers 40%; playing",
        ])
    }

    @Test func theVolumeKeysDeviceHasALineWhenSet() {
        var state = state
        state = .fixture(activeAudioDevice: API.ActiveAudioDevice(
            deviceUID: "x", deviceName: "EarPods", isConnected: false, volume: nil, muted: nil, volumeKeys: "active"))
        #expect(StatusView.lines(state, cliVersion: "0.5.0", style: .plain).contains("Keys     EarPods unplugged"))
    }

    @Test func nothingRoutedSaysSo() {
        #expect(StatusView.lines(.fixture(), cliVersion: "0.5.0", style: .plain).contains("Routed   no apps"))
    }

    @Test func aDifferentAppVersionGetsANote() {
        let lines = StatusView.lines(state, cliVersion: "0.6.0", style: .plain)
        #expect(lines.last == "Note: arlowe 0.6.0, app 0.5.0. Restart Arlowe Audio Router to update it.")
        #expect(StatusView.versionNote(app: "0.5.0", cli: "unknown") == nil)  // a build without a version: no noise
    }

    @Test func aMissingPermissionSaysWhereToAllowIt() {
        let header = StatusView.lines(.fixture(permission: "denied"), cliVersion: "0.5.0", style: .plain)[0]
        #expect(header.hasSuffix("permission denied: allow it in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording"))
    }

    @Test func escapesDeviceNamesInEveryStatusRow() {
        let name = "Desk\u{1B} 🎧"
        let visibleName = #"Desk\u{1B} 🎧"#
        let state = API.State.fixture(
            rules: [.fixture("com.apple.Music", appName: "Music", destinations: [.fixture(name)])],
            systemVolume: API.SystemVolume(deviceUID: "output", deviceName: name, volume: 0.4, muted: false),
            activeAudioDevice: API.ActiveAudioDevice(
                deviceUID: name, deviceName: nil, isConnected: false, volume: nil, muted: nil, volumeKeys: "active"),
            inputDevices: [.fixture(name, isDefault: true)]
        )
        let lines = StatusView.lines(state, cliVersion: state.version, style: .plain)
        #expect(lines.contains("Output   \(visibleName) 40%"))
        #expect(lines.contains("Input    \(visibleName) 50%"))
        #expect(lines.contains("Keys     \(visibleName) unplugged"))
        #expect(lines.contains("Routed   Music -> \(visibleName) 100%; not running"))
    }
}

struct ListViewTests {
    @Test func appsListIsATable() {
        let rows = [
            AppRow(bundleId: "com.apple.Music", name: "Music", isRunning: false, isPlaying: false,
                   rule: .fixture("com.apple.Music", destinations: [.fixture("EarPods", volume: 0.5)])),
            AppRow(bundleId: "com.spotify.client", name: "Spotify", isRunning: true, isPlaying: true, rule: nil),
        ]
        #expect(AppsListView.lines(rows, all: false, style: .plain) == [
            "APP      BUNDLE ID           STATE        ROUTE",
            "Music    com.apple.Music     not running  EarPods 50%",
            "Spotify  com.spotify.client  playing      -",
        ])
    }

    @Test func anEmptyAppsListPointsAtAll() {
        #expect(AppsListView.lines([], all: false, style: .plain)
            == ["No routed or playing apps. Use --all to see every audio app."])
    }

    @Test func appsListJSONHasTheListedAppsAndEveryRule() {
        let spotify = API.App.fixture("Spotify", "com.spotify.client", playing: true)
        let heard = API.App.fixture("heard", "com.apple.heard")
        let rule = API.Rule.fixture("com.apple.Music", destinations: [.fixture("EarPods")])
        let state = API.State.fixture(apps: [spotify, heard], rules: [rule])
        let json = AppsListView.json(AppsSelection.rows(in: state, all: false), state: state)
        #expect(json.apps == [spotify])
        #expect(json.rules == [rule])
    }

    @Test func devicesListShowsRolesAndUIDs() {
        let speakers = API.Device.fixture("MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", transport: "built-in",
                                          isDefault: true, volume: 0.45)
        let monitor = API.Device.fixture("LG ULTRAGEAR", uid: "1E6D", transport: "displayport", volume: nil,
                                         muted: nil, isHidden: true)
        let state = API.State.fixture(devices: [speakers, monitor], activeAudioDevice: API.ActiveAudioDevice(
            deviceUID: "1E6D", deviceName: "LG ULTRAGEAR", isConnected: true, volume: nil, muted: nil,
            volumeKeys: "active"))
        #expect(DevicesListView.lines([speakers, monitor], state: state, style: .plain) == [
            "DEVICE                VOLUME  TYPE         ROLE                 UID",
            "MacBook Pro Speakers  45%     built-in     default              BuiltInSpeakerDevice",
            "LG ULTRAGEAR          -       displayport  volume keys; hidden  1E6D",
        ])
    }

    @Test func deviceTablesEscapeNamesBeforeStylingAndKeepJSONValues() throws {
        let name = "Desk\u{1B}\n"
        let uid = "desk\u{9B}"
        let device = API.Device.fixture(name, uid: uid)
        let state = API.State.fixture(devices: [device])
        let visibleName = #"Desk\u{1B}\u{A}"#
        let visibleUID = #"desk\u{9B}"#
        let colored = Style(colors: true, symbols: true)
        let output = DevicesListView.lines([device], state: state, style: colored)
        #expect(output[1].hasPrefix("\u{1B}[1m\(visibleName)\u{1B}[0m  "))
        #expect(output[1].hasSuffix("\u{1B}[2m\(visibleUID)\u{1B}[0m"))
        let input = InputsListView.lines([device], style: .plain)
        #expect(input[1].hasPrefix(visibleName + "  "))
        #expect(input[1].hasSuffix(visibleUID))

        let json = try JSONOutput.pretty(DevicesListView.JSON(devices: [device]))
        let decoded = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [[String: Any]]]
        #expect(decoded?["devices"]?.first?["name"] as? String == name)
        #expect(decoded?["devices"]?.first?["uid"] as? String == uid)
    }

    @Test func jsonKeepsFieldsThisToolDoesntKnow() throws {
        let raw = Data(#"{"version":"9.0.0","newField":{"b":1,"a":2}}"#.utf8)
        let pretty = try JSONOutput.pretty(raw: raw)
        #expect(pretty.contains(#""newField""#))
        #expect(pretty.contains("\n"))  // pretty-printed
    }
}
