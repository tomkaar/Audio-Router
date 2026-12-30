import AppKit
import Testing
@testable import Arlowe
@testable import ArloweCore

/// The order in `ArloweMood.pick`: the first mood that applies wins.
struct ArloweMoodTests {
    typealias Signals = ArloweMood.Signals

    @Test func idleWhenNothingIsGoingOn() {
        #expect(ArloweMood.pick(Signals()) == .idle)
    }

    /// Nothing playing: nothing to miss, so a muted output alone doesn't make Arlowe muted.
    @Test func idleWhenNothingPlaysEvenIfNothingWouldBeHeard() {
        #expect(ArloweMood.pick(Signals(isPlaying: false, isAudible: false)) == .idle)
    }

    @Test func listeningWhileSomethingIsHeard() {
        #expect(ArloweMood.pick(Signals(isPlaying: true, isAudible: true)) == .listening)
    }

    @Test func mutedWhilePlayingButNothingIsHeard() {
        #expect(ArloweMood.pick(Signals(isPlaying: true, isAudible: false)) == .muted)
    }

    @Test func noOutputBeatsPlaying() {
        #expect(ArloweMood.pick(Signals(hasOutput: false, isPlaying: true, isAudible: false)) == .sleeping)
    }

    @Test func startingBeatsNoOutput() {
        #expect(ArloweMood.pick(Signals(isStarting: true, hasOutput: false)) == .connecting)
    }

    @Test func troubleBeatsEverything() {
        let all = Signals(needsAttention: true, isStarting: true, hasOutput: false, isPlaying: true, isAudible: false)
        #expect(ArloweMood.pick(all) == .confused)
    }

    // MARK: Where a playing app is heard (`PanelModel.devicesCarrying`)

    private let spotify = "com.spotify.client"
    private let speakers = "BuiltInSpeakerDevice"
    private let earPods = "EarPods"

    @Test func unroutedAppPlaysOnTheDefault() {
        #expect(PanelModel.devicesCarrying(rule: nil, statuses: [:], defaultOutputUID: speakers) == [speakers])
    }

    /// The bug this was written for: music routed to the EarPods, speakers (the default) at zero. Only the EarPods
    /// count, so the muted speakers don't make Arlowe muted.
    @Test func routedAppPlaysOnItsDestinationNotTheDefault() {
        let rule = Rule(bundleID: spotify, deviceUID: earPods)
        let carrying = PanelModel.devicesCarrying(rule: rule, statuses: [.device(uid: earPods): .active],
                                                defaultOutputUID: speakers)
        #expect(carrying == [earPods])
    }

    @Test func ruleMutedOrAtZeroIsHeardNowhere() {
        for rule in [Rule(bundleID: spotify, deviceUID: earPods, muted: true),
                     Rule(bundleID: spotify, deviceUID: earPods, volume: 0)] {
            let carrying = PanelModel.devicesCarrying(rule: rule, statuses: [.device(uid: earPods): .active],
                                                    defaultOutputUID: speakers)
            #expect(carrying.isEmpty)
        }
    }

    /// A rule that isn't routing (device unplugged, no permission, an error) leaves the app on the default output.
    @Test func ruleNotRoutingFallsBackToTheDefault() {
        let rule = Rule(bundleID: spotify, deviceUID: earPods)
        let carrying = PanelModel.devicesCarrying(rule: rule, statuses: [.device(uid: earPods): .deviceMissing],
                                                defaultOutputUID: speakers)
        #expect(carrying == [speakers])
    }

    /// Several destinations: each active one the rule doesn't silence; one following the default resolves to it.
    @Test func multiDeviceRuleCountsEachActiveDestination() {
        let rule = Rule(bundleID: spotify, deviceUID: earPods, muted: true,
                        extraDestinations: [Rule.Destination(output: .systemDefault)])
        let carrying = PanelModel.devicesCarrying(rule: rule,
                                                statuses: [.device(uid: earPods): .active, .systemDefault: .active],
                                                defaultOutputUID: speakers)
        #expect(carrying == [speakers])
    }

    @Test func everyMoodHasItsImage() {
        for mood in ArloweMood.allCases {
            #expect(NSImage(named: mood.imageName) != nil, "missing image set \(mood.imageName)")
        }
    }
}
