import ArloweContracts
import Testing

struct ResolverTests {
    typealias Candidate = Resolver.Candidate<String>
    let devices = [
        Candidate(value: "airpods", ids: ["uid-airpods"], names: ["AirPods Pro"], label: "AirPods Pro"),
        Candidate(value: "airplay", ids: ["uid-airplay"], names: ["AirPlay TV"], label: "AirPlay TV"),
        Candidate(value: "speakers", ids: ["BuiltInSpeakerDevice"], names: ["Desk", "MacBook Pro Speakers"],
                  label: "Desk"),
    ]

    func match(_ query: String) -> String {
        switch Resolver.match(query, in: devices) {
        case .one(let value): value
        case .many(let labels): "many: " + labels.joined(separator: ", ")
        case .none: "none"
        }
    }

    @Test func anExactIDWins() {
        #expect(match("uid-airpods") == "airpods")
        #expect(match("UID-AIRPODS") == "airpods")  // case-insensitive
    }

    @Test func thenAnExactNameIncludingMacOSsName() {
        #expect(match("airpods pro") == "airpods")
        #expect(match("macbook pro speakers") == "speakers")
        #expect(match("Desk") == "speakers")
    }

    @Test func thenAUniquePrefix() {
        #expect(match("airp") == "many: AirPods Pro, AirPlay TV")
        #expect(match("airpo") == "airpods")
        #expect(match("mac") == "speakers")
        #expect(match("BuiltIn") == "speakers")  // IDs too
    }

    @Test func anEarlierStepDecidesEvenIfALaterOneWouldMatchMore() {
        // "air" is the exact name of one and a prefix of both: the exact name (step 2) decides before prefixes.
        let cs = [Candidate(value: "a", ids: [], names: ["Air"], label: "Air"),
                  Candidate(value: "b", ids: [], names: ["Air Max"], label: "Air Max")]
        guard case .one("a") = Resolver.match("air", in: cs) else {
            Issue.record("the exact name should win over the prefix")
            return
        }
    }

    @Test func nothingMatches() {
        #expect(match("hdmi") == "none")
        #expect(match("pods") == "none")  // no substring matching
    }
}

struct TargetsTests {
    let spotifyRule = API.Rule.fixture("com.spotify.client", appName: "Spotify",
                                       destinations: [.fixture("AirPods Pro", uid: "pods", volume: 0.8),
                                                      .fixture("MacBook Pro Speakers", followsDefault: true)])
    var state: API.State {
        .fixture(devices: [.fixture("MacBook Pro Speakers", uid: "spk", isDefault: true),
                           .fixture("AirPods Pro", uid: "pods"), .fixture("AirPlay TV", uid: "tv"),
                           .fixture("LG ULTRAGEAR", uid: "lg", isHidden: true)],
                 apps: [.fixture("Spotify", "com.spotify.client", playing: true), .fixture("Siri", "com.apple.Siri")],
                 rules: [spotifyRule])
    }

    @Test func appsByNameIDOrPrefix() throws {
        #expect(try Targets.app("spotify", in: state).rule == spotifyRule)
        #expect(try Targets.app("com.apple.siri", in: state).name == "Siri")
        #expect(try Targets.app("spo", in: state).bundleId == "com.spotify.client")
    }

    @Test func anAmbiguousAppIsExit2AndListsTheChoices() {
        #expect(throws: CLIError.ambiguous("\"s\" matches 2 apps: Siri and Spotify. Be more specific or use the bundle ID.")) {
            try Targets.app("s", in: state)
        }
    }

    @Test func anUnknownBundleIDIsTakenAsIs() throws {
        let app = try Targets.app("com.apple.Music", in: state)
        #expect(app == AppTarget(bundleId: "com.apple.Music", name: "com.apple.Music", rule: nil))
    }

    @Test func anUnknownNameSaysWhatIsThere() {
        #expect(throws: CLIError.notFound("No app named \"Spotfy\". Routed or playing now: Spotify. For an app that isn't running, use its bundle ID.")) {
            try Targets.app("Spotfy", in: state)
        }
    }

    @Test func devicesIncludingHiddenAndDefault() throws {
        #expect(try Targets.device("airpods pro", in: state) == .device(uid: "pods", name: "AirPods Pro"))
        #expect(try Targets.device("lg", in: state) == .device(uid: "lg", name: "LG ULTRAGEAR"))
        #expect(try Targets.device("default", in: state) == .systemDefault(currentName: "MacBook Pro Speakers"))
        #expect(throws: CLIError.ambiguous("\"air\" matches 2 devices: AirPods Pro and AirPlay TV. Be more specific or use the UID.")) {
            try Targets.device("air", in: state)
        }
    }

    @Test func destinationsAreMatchedAmongTheAppsDevicesOnly() throws {
        let app = try Targets.app("spotify", in: state)
        #expect(try Targets.destination("airpods", of: app).deviceUID == "pods")
        #expect(try Targets.destination("default", of: app).followsSystemDefault)
        #expect(throws: CLIError.notFound("Spotify doesn't play on \"airplay\". It plays on AirPods Pro and default (MacBook Pro Speakers).")) {
            try Targets.destination("airplay", of: app)
        }
    }

    @Test func bundleIDShapes() {
        #expect(Targets.looksLikeBundleID("com.apple.Music"))
        #expect(Targets.looksLikeBundleID("org.video_lan.vlc-x"))
        #expect(!Targets.looksLikeBundleID("Spotify"))
        #expect(!Targets.looksLikeBundleID("com..x"))
        #expect(!Targets.looksLikeBundleID("my app.x"))
    }
}
