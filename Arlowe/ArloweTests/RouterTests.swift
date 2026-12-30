import CoreAudio
import Testing
@testable import ArloweAudio
@testable import Arlowe
@testable import ArloweCore

// MARK: - Fixtures

private let speakers = "BuiltInSpeakerDevice"
private let earpods = "AppleUSBAudioEngine:EarPods"

/// An app as ProcessMonitor would report it: its main process, optional owned helpers and shared-helper objects.
private func app(
    _ bundleID: String, owned: [String] = [], shared: [AudioObjectID] = [], objectBase: AudioObjectID = 100
) -> AudioApp {
    let identity = AppIdentity(bundleID: bundleID, name: bundleID)
    var processes = [AudioProcess(objectID: objectBase, pid: pid_t(objectBase), bundleID: bundleID,
                                  processName: nil, isPlaying: false, app: identity)]
    for (offset, helper) in owned.enumerated() {
        let id = objectBase + 1 + AudioObjectID(offset)
        processes.append(AudioProcess(objectID: id, pid: pid_t(id), bundleID: helper,
                                      processName: nil, isPlaying: false, app: identity))
    }
    for object in shared {
        processes.append(AudioProcess(objectID: object, pid: pid_t(object), bundleID: "com.apple.WebKit.GPU",
                                      processName: nil, isPlaying: true, app: identity))
    }
    return AudioApp.group(processes)[0]
}

private func inputs(
    _ rules: [Rule], devices: Set<String> = [speakers, earpods], defaultOutput: String? = speakers,
    apps: [AudioApp] = [], permission: AudioCapturePermissionStatus = .granted
) -> RouterInputs {
    RouterInputs(permission: permission, rules: rules, deviceUIDs: devices, defaultOutputUID: defaultOutput, apps: apps)
}

private let music = Rule(bundleID: "com.apple.Music", deviceUID: earpods)
private let musicBundleKey = RouteKey(bundleID: "com.apple.Music", output: .device(uid: earpods), kind: .bundle)

/// Collects what the Router asks to persist.
@MainActor final class LearnedHelpers {
    var calls: [(bundleID: String, helperIDs: [String])] = []
}

// MARK: - Router

@MainActor
struct RouterTests {
    let backend = FakeBackend()
    let learned = LearnedHelpers()
    let router: Router

    init() {
        let learned = learned
        router = Router(backend: backend) { learned.calls.append(($0, $1)) }
    }

    @Test func aRuleWithItsDevicePresentStartsABundleTap() throws {
        router.reconcile(inputs([music]))

        let route = try #require(backend.running.first)
        #expect(backend.running.count == 1)
        #expect(route.target == .bundleIDs(["com.apple.Music"]))
        #expect(route.outputUID == earpods)
        #expect(router.running[musicBundleKey] == PlannedRoute(target: route.target, outputUID: earpods))
        // Tapped before launch (spike 1.5c), so it waits for the app.
        #expect(router.statuses["com.apple.Music"] == .waitingForApp)
    }

    @Test func runningAppMakesTheRuleActive() {
        router.reconcile(inputs([music], apps: [app("com.apple.Music")]))
        #expect(router.statuses["com.apple.Music"] == .active)
    }

    @Test func sameInputsTwiceChangeNothing() {
        router.reconcile(inputs([music]))
        router.reconcile(inputs([music]))
        #expect(backend.started.count == 1)
        #expect(backend.running.count == 1)
    }

    @Test func missingDeviceStartsNothing() {
        router.reconcile(inputs([music], devices: [speakers]))
        #expect(backend.started.isEmpty)
        #expect(router.statuses["com.apple.Music"] == .deviceMissing)
    }

    @Test func unplugFallsBackAndReplugRestores() {
        router.reconcile(inputs([music]))
        let first = backend.started[0]

        router.reconcile(inputs([music], devices: [speakers]))   // EarPods unplugged
        #expect(first.isStopped)
        #expect(backend.running.isEmpty)
        #expect(router.statuses["com.apple.Music"] == .deviceMissing)
        #expect(router.running.isEmpty)

        router.reconcile(inputs([music]))                         // plugged back in
        #expect(backend.running.count == 1)
        #expect(backend.started.count == 2)
        #expect(router.statuses["com.apple.Music"] == .waitingForApp)
    }

    @Test func changingTheDeviceStopsThenStarts() {
        router.reconcile(inputs([music]))
        var moved = music
        moved.output = .device(uid: speakers)
        router.reconcile(inputs([moved]))

        #expect(backend.started.map(\.outputUID) == [earpods, speakers])
        #expect(backend.started[0].isStopped)
        #expect(backend.running.map(\.outputUID) == [speakers])
    }

    @Test func deletingTheRuleStopsItsRoute() {
        router.reconcile(inputs([music]))
        router.reconcile(inputs([]))
        #expect(backend.running.isEmpty)
        #expect(router.statuses.isEmpty)
    }

    @Test func aFailedStartIsAnErrorAndIsRetried() {
        backend.failure = { _, _ in .failed(at: .createTap, status: 560947818) }
        router.reconcile(inputs([music]))
        #expect(backend.running.isEmpty)
        guard case .error(let message) = router.statuses["com.apple.Music"] else {
            Issue.record("expected an error status, got \(String(describing: router.statuses["com.apple.Music"]))")
            return
        }
        #expect(message.contains("process tap"))

        backend.failure = { _, _ in nil }
        router.reconcile(inputs([music]))
        #expect(backend.running.count == 1)
        #expect(router.statuses["com.apple.Music"] == .waitingForApp)
    }

    @Test(arguments: [AudioCapturePermissionStatus.denied, .notDetermined, .unknown])
    func withoutPermissionNothingIsTapped(permission: AudioCapturePermissionStatus) {
        router.reconcile(inputs([music]))
        router.reconcile(inputs([music], permission: permission))   // revoked
        #expect(backend.running.isEmpty)
        #expect(router.statuses["com.apple.Music"] == .noPermission)
    }

    @Test func aNewOwnedHelperRebuildsTheTapAndIsLearned() {
        let chrome = Rule(bundleID: "com.google.Chrome", deviceUID: earpods)
        router.reconcile(inputs([chrome], apps: [app("com.google.Chrome")]))
        #expect(backend.running.map(\.target) == [.bundleIDs(["com.google.Chrome"])])

        let withHelper = app("com.google.Chrome", owned: ["com.google.Chrome.helper"])
        router.reconcile(inputs([chrome], apps: [withHelper]))
        #expect(backend.running.map(\.target) == [.bundleIDs(["com.google.Chrome", "com.google.Chrome.helper"])])
        #expect(backend.started[0].isStopped)
        #expect(learned.calls.map(\.bundleID) == ["com.google.Chrome"])
        #expect(learned.calls.first?.helperIDs == ["com.google.Chrome.helper"])

        // The store saved it; the reconcile that follows plans the identical tap: no second rebuild, nothing to learn.
        let saved = Rule(bundleID: "com.google.Chrome", deviceUID: earpods, helperBundleIDs: ["com.google.Chrome.helper"])
        router.reconcile(inputs([saved], apps: [withHelper]))
        #expect(backend.started.count == 2)
        #expect(learned.calls.count == 1)
    }

    @Test func savedHelpersAreTappedBeforeTheAppRuns() {
        let saved = Rule(bundleID: "com.google.Chrome", deviceUID: earpods, helperBundleIDs: ["com.google.Chrome.helper"])
        router.reconcile(inputs([saved]))
        #expect(backend.running.map(\.target) == [.bundleIDs(["com.google.Chrome", "com.google.Chrome.helper"])])
    }

    @Test func sharedHelperGetsAnObjectTapThatFollowsTheProcess() {
        let safari = Rule(bundleID: "com.apple.Safari", deviceUID: earpods)
        router.reconcile(inputs([safari], apps: [app("com.apple.Safari", shared: [124])]))

        let targets = Set(backend.running.map(\.target))
        #expect(targets == [.bundleIDs(["com.apple.Safari"]), .processObjects([124])])
        #expect(backend.running.allSatisfy { $0.outputUID == earpods })
        #expect(router.statuses["com.apple.Safari"] == .active)

        // The GPU process restarts with a new object ID → the object tap is rebuilt, the bundle tap stays.
        router.reconcile(inputs([safari], apps: [app("com.apple.Safari", shared: [131])]))
        #expect(Set(backend.running.map(\.target)) == [.bundleIDs(["com.apple.Safari"]), .processObjects([131])])
        #expect(backend.started.count == 3)

        // Safari quits → only the bundle tap remains, waiting for the next launch.
        router.reconcile(inputs([safari]))
        #expect(backend.running.map(\.target) == [.bundleIDs(["com.apple.Safari"])])
        #expect(router.statuses["com.apple.Safari"] == .waitingForApp)
    }

    @Test func rulesAreIndependent() {
        let safari = Rule(bundleID: "com.apple.Safari", deviceUID: speakers)
        backend.failure = { target, _ in target == .bundleIDs(["com.apple.Safari"]) ? .outputDeviceNotFound(uid: speakers) : nil }
        router.reconcile(inputs([music, safari]))

        #expect(backend.running.map(\.target) == [.bundleIDs(["com.apple.Music"])])
        #expect(router.statuses["com.apple.Music"] == .waitingForApp)
        #expect(router.statuses["com.apple.Safari"]?.code == "error")
    }

    @Test func stopAllStopsEverything() {
        router.reconcile(inputs([music, Rule(bundleID: "com.apple.Safari", deviceUID: speakers)]))
        router.stopAll()
        #expect(backend.running.isEmpty)
        #expect(backend.started.allSatisfy { $0.stopCount == 1 })
        #expect(router.running.isEmpty)
    }
}

// MARK: - RoutePlan (pure)

struct RoutePlanTests {
    @Test func appsMatchRulesCaseInsensitively() {
        let plan = RoutePlan(inputs([Rule(bundleID: "com.apple.music", deviceUID: earpods)], apps: [app("com.apple.Music")]))
        #expect(plan.appsRunning == ["com.apple.music"])
    }

    @Test func helpersAreLearnedEvenWhileBlocked() {
        let chrome = Rule(bundleID: "com.google.Chrome", deviceUID: earpods)
        let plan = RoutePlan(inputs([chrome], devices: [speakers],
                                    apps: [app("com.google.Chrome", owned: ["com.google.Chrome.helper"])]))
        #expect(plan.routes.isEmpty)
        #expect(plan.blocked["com.google.Chrome"] == .deviceMissing)
        #expect(plan.helpersToLearn["com.google.Chrome"] == ["com.google.Chrome.helper"])
    }

    @Test func statusCodesMatchTheAPIContract() {
        #expect([RuleStatus.active, .waitingForApp, .deviceMissing, .noPermission, .error("x")].map(\.code)
                == ["active", "waiting-for-app", "device-missing", "no-permission", "error"])
    }
}

// MARK: - Volume (phase 6)

@MainActor
struct RouterVolumeTests {
    let backend = FakeBackend()
    let router: Router

    init() {
        router = Router(backend: backend)
    }

    private func musicAt(_ volume: Double, device: String = earpods) -> Rule {
        Rule(bundleID: "com.apple.Music", deviceUID: device, volume: volume)
    }

    @Test func aRouteStartsAtItsRulesVolume() throws {
        router.reconcile(inputs([musicAt(0.3)]))
        let route = try #require(backend.running.first)
        #expect(route.volumeHistory == [0.3])   // started at 0.3: no fade from 100%
    }

    @Test func changingTheVolumeAdjustsTheRunningRouteWithoutRestartingIt() throws {
        router.reconcile(inputs([musicAt(1)]))
        router.reconcile(inputs([musicAt(0.4)]))

        #expect(backend.started.count == 1)     // same tap, no gap
        let route = try #require(backend.running.first)
        #expect(route.volumeHistory == [1, 0.4])

        router.reconcile(inputs([musicAt(0.4)]))   // unchanged → no call
        #expect(route.volumeHistory == [1, 0.4])
    }

    @Test func bothSafariTapsGetTheSameVolume() {
        let safari = Rule(bundleID: "com.apple.Safari", deviceUID: earpods, volume: 0.5)
        router.reconcile(inputs([safari], apps: [app("com.apple.Safari", shared: [124])]))
        #expect(backend.running.count == 2)
        #expect(backend.running.allSatisfy { $0.volume == 0.5 })

        var quieter = safari
        quieter.volume = 0.2
        router.reconcile(inputs([quieter], apps: [app("com.apple.Safari", shared: [124])]))
        #expect(backend.started.count == 2)
        #expect(backend.running.allSatisfy { $0.volume == 0.2 })
    }

    /// To the Router a mute is just level 0: the same ramp, the same tap.
    @Test func mutingFadesToSilenceAndBackWithoutRestarting() throws {
        let music = musicAt(0.4)
        var muted = music
        muted.muted = true
        router.reconcile(inputs([music]))
        router.reconcile(inputs([muted]))
        router.reconcile(inputs([music]))

        #expect(backend.started.count == 1)
        let route = try #require(backend.running.first)
        #expect(route.volumeHistory == [0.4, 0, 0.4])
    }

    @Test func aMutedRuleStartsSilent() throws {
        var muted = musicAt(0.4)
        muted.muted = true
        router.reconcile(inputs([muted]))
        #expect(try #require(backend.running.first).volumeHistory == [0])
    }

    @Test func aDeviceChangeRestartsAtTheCurrentVolume() {
        router.reconcile(inputs([musicAt(0.6)]))
        router.reconcile(inputs([musicAt(0.6, device: speakers)]))
        #expect(backend.started.map(\.volumeHistory) == [[0.6], [0.6]])
    }
}

// MARK: - Following the system default (phase 6.4)

@MainActor
struct RouterDefaultOutputTests {
    let backend = FakeBackend()
    let router: Router

    init() {
        router = Router(backend: backend)
    }

    private let safari = Rule(bundleID: "com.apple.Safari", output: .systemDefault, volume: 0.4)

    @Test func aDefaultFollowingRuleRoutesToTheCurrentDefault() throws {
        router.reconcile(inputs([safari], defaultOutput: speakers))
        let route = try #require(backend.running.first)
        #expect(route.outputUID == speakers)
        #expect(route.volume == 0.4)
        #expect(router.statuses["com.apple.Safari"] == .waitingForApp)
    }

    @Test func changingTheDefaultMovesTheRouteAtTheSameVolume() {
        router.reconcile(inputs([safari], defaultOutput: speakers))
        router.reconcile(inputs([safari], defaultOutput: earpods))

        #expect(backend.started.map(\.outputUID) == [speakers, earpods])
        #expect(backend.started[0].isStopped)
        #expect(backend.started.map(\.volumeHistory) == [[0.4], [0.4]])
    }

    @Test func noUsableDefaultIsDeviceMissing() {
        router.reconcile(inputs([safari], defaultOutput: nil))
        #expect(router.statuses["com.apple.Safari"] == .deviceMissing)

        // A default we don't list (none of our output devices) can't be routed to either.
        router.reconcile(inputs([safari], defaultOutput: "SomethingElse"))
        #expect(router.statuses["com.apple.Safari"] == .deviceMissing)
        #expect(backend.started.isEmpty)
    }

    @Test func fixedDeviceRulesIgnoreDefaultChanges() {
        router.reconcile(inputs([music], defaultOutput: speakers))
        router.reconcile(inputs([music], defaultOutput: earpods))
        #expect(backend.started.count == 1)
        #expect(backend.running.map(\.outputUID) == [earpods])
    }
}

// MARK: - Several destinations (phase 11)

@MainActor
struct RouterDestinationTests {
    let backend = FakeBackend()
    let router: Router

    init() {
        router = Router(backend: backend)
    }

    private let headphones = "58-18-62-38-AE-26:output"

    /// Music on the EarPods (main) and the speakers at half volume.
    private func musicOnTwo(speakersVolume: Double = 0.5) -> Rule {
        Rule(bundleID: "com.apple.Music", deviceUID: earpods,
             extraDestinations: [.init(output: .device(uid: speakers), volume: speakersVolume)])
    }

    private func status(_ bundleID: String, _ output: Rule.Output) -> RuleStatus? {
        router.destinationStatuses[bundleID]?[output]
    }

    /// Each destination is its own route (spike 11.1): the same tap target, its own device, its own volume.
    @Test func eachDestinationGetsItsOwnRoute() {
        router.reconcile(inputs([musicOnTwo()]))

        #expect(Set(backend.running.map(\.outputUID)) == [earpods, speakers])
        #expect(Set(backend.running.map(\.target)) == [.bundleIDs(["com.apple.Music"])])
        #expect(backend.running.first { $0.outputUID == earpods }?.volume == 1)
        #expect(backend.running.first { $0.outputUID == speakers }?.volume == 0.5)
        #expect(router.statuses["com.apple.Music"] == .waitingForApp)
        #expect(status("com.apple.Music", .device(uid: earpods)) == .waitingForApp)
        #expect(status("com.apple.Music", .device(uid: speakers)) == .waitingForApp)
    }

    @Test func aDestinationsVolumeChangesOnlyItsOwnRoute() {
        router.reconcile(inputs([musicOnTwo()]))
        router.reconcile(inputs([musicOnTwo(speakersVolume: 0.2)]))

        #expect(backend.started.count == 2)  // nothing restarted
        #expect(backend.running.first { $0.outputUID == speakers }?.volumeHistory == [0.5, 0.2])
        #expect(backend.running.first { $0.outputUID == earpods }?.volumeHistory == [1])
    }

    /// Adding or removing a destination starts or stops only that one: the others play on without a gap.
    @Test func addingAndRemovingADestinationLeavesTheOthersAlone() {
        let single = music
        router.reconcile(inputs([single]))
        let main = backend.started[0]

        router.reconcile(inputs([musicOnTwo()]))
        #expect(backend.started.count == 2)
        #expect(!main.isStopped)

        router.reconcile(inputs([single]))
        #expect(backend.running.map(\.outputUID) == [earpods])
        #expect(!main.isStopped)
    }

    /// An unplugged destination doesn't stop the others, and the rule still counts as playing.
    @Test func aMissingDestinationDoesNotBlockTheOthers() {
        router.reconcile(inputs([musicOnTwo()], devices: [speakers]))

        #expect(backend.running.map(\.outputUID) == [speakers])
        #expect(router.statuses["com.apple.Music"] == .waitingForApp)
        #expect(status("com.apple.Music", .device(uid: earpods)) == .deviceMissing)
        #expect(status("com.apple.Music", .device(uid: speakers)) == .waitingForApp)
    }

    @Test func withEveryDestinationMissingTheRuleIsDeviceMissing() {
        let rule = Rule(bundleID: "com.apple.Music", deviceUID: earpods,
                        extraDestinations: [.init(output: .device(uid: headphones))])
        router.reconcile(inputs([rule], devices: [speakers]))

        #expect(backend.running.isEmpty)
        #expect(router.statuses["com.apple.Music"] == .deviceMissing)
    }

    /// "The default" and the device that's the default right now would play the app twice on one device: the first
    /// destination plays it. When the default moves, both get their own route.
    @Test func twoDestinationsOnOneDevicePlayOnce() {
        let rule = Rule(bundleID: "com.apple.Music", output: .systemDefault,
                        extraDestinations: [.init(output: .device(uid: speakers), volume: 0.5)])
        router.reconcile(inputs([rule], defaultOutput: speakers))

        #expect(backend.running.map(\.outputUID) == [speakers])
        #expect(backend.running.first?.volume == 1)  // the main destination's
        #expect(status("com.apple.Music", .device(uid: speakers)) == .sameDevice)

        router.reconcile(inputs([rule], defaultOutput: earpods))
        #expect(Set(backend.running.map(\.outputUID)) == [earpods, speakers])
        #expect(status("com.apple.Music", .device(uid: speakers)) == .waitingForApp)
    }

    /// A failure on one destination is the rule's status (never hidden by another that plays), and doesn't stop the
    /// others from starting.
    @Test func anErrorOnOneDestinationIsTheRulesStatus() {
        backend.failure = { _, uid in uid == speakers ? .outputDeviceNotFound(uid: uid) : nil }
        router.reconcile(inputs([musicOnTwo()], apps: [app("com.apple.Music")]))

        #expect(backend.running.map(\.outputUID) == [earpods])
        #expect(router.statuses["com.apple.Music"]?.code == "error")
        #expect(status("com.apple.Music", .device(uid: earpods)) == .active)
        #expect(status("com.apple.Music", .device(uid: speakers))?.code == "error")
    }

    /// Safari's shared-helper tap follows the app to every destination.
    @Test func sharedHelperTapsGoToEveryDestination() {
        let safari = Rule(bundleID: "com.apple.Safari", deviceUID: earpods,
                          extraDestinations: [.init(output: .device(uid: speakers))])
        router.reconcile(inputs([safari], apps: [app("com.apple.Safari", shared: [124])]))

        #expect(backend.running.count == 4)
        let objectTaps = backend.running.filter { $0.target == .processObjects([124]) }
        #expect(Set(objectTaps.map(\.outputUID)) == [earpods, speakers])
    }

    @Test func withoutPermissionEveryDestinationSaysSo() {
        router.reconcile(inputs([musicOnTwo()], permission: .denied))

        #expect(backend.started.isEmpty)
        #expect(router.statuses["com.apple.Music"] == .noPermission)
        #expect(status("com.apple.Music", .device(uid: earpods)) == .noPermission)
        #expect(status("com.apple.Music", .device(uid: speakers)) == .noPermission)
    }
}
