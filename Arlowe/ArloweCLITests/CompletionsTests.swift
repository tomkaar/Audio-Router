import ArloweContracts
import Foundation
import Testing

struct CompletionsTests {
    let spotify = API.App.fixture("Spotify", "com.spotify.client", playing: true)
    let heard = API.App.fixture("heard", "com.apple.heard")
    let musicRule = API.Rule.fixture("com.apple.Music", appName: "Music", destinations: [.fixture("EarPods")])
    let speakers = API.Device.fixture("MacBook Pro Speakers", transport: "built-in", isDefault: true)
    let earPods = API.Device.fixture("EarPods")
    let monitor = API.Device.fixture("LG ULTRAGEAR", transport: "displayport", isHidden: true)

    // MARK: Names

    @Test func appsAreEveryAppWithAudioPlusRoutedOnes() {
        let state = API.State.fixture(apps: [spotify, heard], rules: [musicRule])
        #expect(Completions.appNames(in: state, routedOnly: false) == ["heard", "Music", "Spotify"])
    }

    @Test func unrouteOffersOnlyRoutedApps() {
        let state = API.State.fixture(apps: [spotify, heard], rules: [musicRule])
        #expect(Completions.appNames(in: state, routedOnly: true) == ["Music"])
    }

    @Test func devicesLeaveHiddenOnesOutAndEndWithDefault() {
        let state = API.State.fixture(devices: [earPods, monitor, speakers])
        #expect(Completions.deviceNames(in: state, includingDefault: true)
            == ["MacBook Pro Speakers", "EarPods", "default"])
        #expect(Completions.deviceNames(in: state, includingDefault: false) == ["MacBook Pro Speakers", "EarPods"])
    }

    @Test func destinationsAreTheAppsDevicesWithDefaultForAFollowingOne() {
        let rule = API.Rule.fixture("com.spotify.client", appName: "Spotify",
                                    destinations: [.fixture("MacBook Pro Speakers", followsDefault: true),
                                                   .fixture("EarPods")])
        let state = API.State.fixture(apps: [spotify], rules: [rule])
        #expect(Completions.destinationNames(of: "spot", in: state) == ["default", "EarPods"])
    }

    @Test func noDestinationsForAnUnroutedUnknownOrAmbiguousApp() {
        let state = API.State.fixture(apps: [spotify, API.App.fixture("Spotlight", "com.apple.Spotlight")],
                                      rules: [musicRule])
        #expect(Completions.destinationNames(of: "Spotify", in: state).isEmpty)  // no rule
        #expect(Completions.destinationNames(of: "nothing", in: state).isEmpty)
        #expect(Completions.destinationNames(of: "spot", in: state).isEmpty)  // Spotify or Spotlight
    }

    // MARK: Reading the command line

    @Test(arguments: [
        (["arlowe", "apps", "mute", "Spotify", "--device", ""], "Spotify"),
        (["arlowe", "apps", "volume", "spot", "50", "--device", ""], "spot"),
        (["arlowe", "apps", "volume", "--device", "EarPods", "Music", "50"], "Music"),  // the option comes first
        (["arlowe", "apps", "unroute", "--device", ""], nil),  // no app yet
        (["arlowe", "apps", "mute", "\"Google Chrome\"", "--device", ""], "Google Chrome"),
        (["arlowe", "devices", "list"], nil),
    ] as [([String], String?)])
    func theAppIsTheFirstArgumentAfterTheSubcommand(words: [String], app: String?) {
        #expect(Completions.appWord(in: words) == app)
    }

    @Test(arguments: [
        ("Spotify", "Spotify"),
        ("\"AirPods Pro\"", "AirPods Pro"),
        ("'AirPods Pro'", "AirPods Pro"),
        ("AirPods\\ Pro", "AirPods Pro"),
        ("\"AirPods", "AirPods"),  // still typing
    ])
    func shellQuotingIsTakenOff(word: String, text: String) {
        #expect(Completions.unquote(word) == text)
    }

    // MARK: Live

    @Test func noSocketMeansNoCandidates() {
        let client = APIClient(socketPath: "/nonexistent/arlowe-test.sock", timeout: 0.3)
        #expect(Completions.state(client: client) == nil)
    }
}
