import ArloweContracts
import Testing

struct AppsSelectionTests {
    let spotify = API.App.fixture("Spotify", "com.spotify.client", playing: true)
    let chrome = API.App.fixture("Google Chrome", "com.google.Chrome", playing: false)
    let heard = API.App.fixture("heard", "com.apple.heard", playing: false)
    let musicRule = API.Rule.fixture("com.apple.Music", appName: "Music", destinations: [.fixture("EarPods")])

    @Test func byDefaultRoutedAndPlayingApps() {
        let state = API.State.fixture(apps: [spotify, chrome, heard], rules: [musicRule])
        let rows = AppsSelection.rows(in: state, all: false)
        #expect(rows.map(\.name) == ["Music", "Spotify"])
        #expect(rows[0] == AppRow(bundleId: "com.apple.Music", name: "Music", isRunning: false, isPlaying: false,
                                  rule: musicRule))
        #expect(rows[1].isPlaying && rows[1].rule == nil)
    }

    @Test func allAddsEveryAudioApp() {
        let state = API.State.fixture(apps: [spotify, chrome, heard], rules: [musicRule])
        #expect(AppsSelection.rows(in: state, all: true).map(\.name) == ["Google Chrome", "heard", "Music", "Spotify"])
    }

    @Test func aRoutedAppThatRunsIsOneRowWithItsLiveState() {
        // Bundle IDs compare case-insensitively, as everywhere in the API.
        let rule = API.Rule.fixture("COM.SPOTIFY.CLIENT", appName: "Spotify", destinations: [.fixture("EarPods")])
        let rows = AppsSelection.rows(in: .fixture(apps: [spotify], rules: [rule]), all: true)
        #expect(rows.count == 1)
        #expect(rows[0].isRunning && rows[0].isPlaying && rows[0].rule == rule)
    }

    @Test func aRuleWithoutANameUsesTheRunningAppsNameThenItsBundleID() {
        let rule = API.Rule.fixture("com.google.Chrome", destinations: [.fixture("EarPods")])
        #expect(AppsSelection.rows(in: .fixture(apps: [chrome], rules: [rule]), all: false)[0].name == "Google Chrome")
        #expect(AppsSelection.rows(in: .fixture(rules: [rule]), all: false)[0].name == "com.google.Chrome")
    }
}

struct DevicesSelectionTests {
    let speakers = API.Device.fixture("MacBook Pro Speakers", transport: "built-in", isDefault: true)
    let earPods = API.Device.fixture("EarPods")
    let monitor = API.Device.fixture("LG ULTRAGEAR", transport: "displayport", isHidden: true)
    let airPods = API.Device.fixture("AirPods Pro", transport: "bluetooth")

    @Test func theDefaultComesFirstThenByName() {
        let state = API.State.fixture(devices: [earPods, airPods, speakers])
        #expect(DevicesSelection.devices(in: state, all: false).map(\.name)
            == ["MacBook Pro Speakers", "AirPods Pro", "EarPods"])
    }

    @Test func hiddenDevicesAreLeftOutUnlessAll() {
        let state = API.State.fixture(devices: [speakers, monitor])
        #expect(DevicesSelection.devices(in: state, all: false).map(\.name) == ["MacBook Pro Speakers"])
        #expect(DevicesSelection.devices(in: state, all: true).map(\.name) == ["MacBook Pro Speakers", "LG ULTRAGEAR"])
    }

    @Test(arguments: ["default", "volume keys", "rule"])
    func aHiddenDeviceInUseStaysListed(use: String) {
        var hidden = monitor
        var active: API.ActiveAudioDevice?
        var rules: [API.Rule] = []
        switch use {
        case "default":
            hidden = .fixture("LG ULTRAGEAR", isDefault: true, isHidden: true)
        case "volume keys":
            active = API.ActiveAudioDevice(deviceUID: "LG ULTRAGEAR", deviceName: "LG ULTRAGEAR", isConnected: true,
                                           volume: 0.5, muted: false, volumeKeys: "active")
        default:
            rules = [.fixture("com.apple.Music", destinations: [.fixture("EarPods"), .fixture("LG ULTRAGEAR")])]
        }
        let state = API.State.fixture(devices: [earPods, hidden], rules: rules, activeAudioDevice: active)
        #expect(DevicesSelection.devices(in: state, all: false).map(\.name).contains("LG ULTRAGEAR"))
    }
}
