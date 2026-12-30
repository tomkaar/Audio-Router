import Testing

struct LevelPlanTests {
    let unrouted = AppTarget(bundleId: "com.spotify.client", name: "Spotify", rule: nil)
    let pods = API.Destination.fixture("AirPods Pro", uid: "pods", volume: 0.8)
    let desk = API.Destination.fixture("Desk Speakers", uid: "desk", volume: 0.4, muted: true)
    let followsDefault = API.Destination.fixture("MacBook Pro Speakers", followsDefault: true)

    func app(_ destinations: [API.Destination]) -> AppTarget {
        AppTarget(bundleId: "com.spotify.client", name: "Spotify",
                  rule: .fixture("com.spotify.client", appName: "Spotify", destinations: destinations))
    }

    @Test func anUnroutedAppGetsARuleThatFollowsTheDefault() throws {
        let plan = try LevelPlan.plan(.mute, app: unrouted, destination: nil)
        #expect(plan.requests.map(\.action) == [.putAppMute(bundleId: "com.spotify.client", API.PutAppMute(muted: true, createRule: true))])
        #expect(plan.message == "Spotify muted (now routed: follows the system default).")

        let volume = try LevelPlan.plan(.volume(0.5), app: unrouted, destination: nil)
        #expect(volume.requests.map(\.action) == [.putRule(bundleId: "com.spotify.client", API.PutRule(deviceUID: nil, followsSystemDefault: true,
                                                                       appName: "Spotify", volume: 0.5, muted: false))])
        #expect(volume.requests[0].path == "/v1/rules/com.spotify.client")
    }

    @Test func muteIsOneRequestForEveryDestination() throws {
        let plan = try LevelPlan.plan(.mute, app: app([pods, followsDefault]), destination: nil)
        #expect(plan.requests.map(\.action) == [
            .putAppMute(bundleId: "com.spotify.client", API.PutAppMute(muted: true, createRule: true)),
        ])
        #expect(plan.requests[0].method == "PUT")
        #expect(plan.requests[0].path == "/v1/rules/com.spotify.client/mute")
        #expect(plan.message == "Spotify muted on AirPods Pro and default (MacBook Pro Speakers).")
    }

    @Test func volumeAlsoUnmutes() throws {
        let plan = try LevelPlan.plan(.volume(0.5), app: app([desk]), destination: nil)
        #expect(plan.requests.map(\.action) == [.putDestination(bundleId: "com.spotify.client", device: "desk", API.PutDestination(volume: 0.5, muted: false))])
        #expect(plan.message == "Spotify set to 50% on Desk Speakers (unmuted).")
    }

    @Test func volumeOnSeveralDevicesNeedsToKnowWhich() throws {
        #expect(throws: CLIError.ambiguous("Spotify plays on 2 devices (AirPods Pro 80% and Desk Speakers muted). Pick one with --device, or use --all.")) {
            try LevelPlan.plan(.volume(0.5), app: app([pods, desk]), destination: nil)
        }
        #expect(try LevelPlan.plan(.volume(0.5), app: app([pods, desk]), destination: desk).requests.count == 1)
        #expect(try LevelPlan.plan(.volume(0.5), app: app([pods, desk]), destination: nil, all: true).requests.count == 2)
    }

    @Test func oneDeviceWithDevice() throws {
        let plan = try LevelPlan.plan(.unmute, app: app([pods, desk]), destination: desk)
        #expect(plan.requests.map(\.action) == [.putDestination(bundleId: "com.spotify.client", device: "desk", API.PutDestination(volume: nil, muted: false))])
        #expect(plan.requests.map(\.label) == ["Desk Speakers"])
        let onDefault = try LevelPlan.plan(.mute, app: app([pods, followsDefault]), destination: followsDefault)
        #expect(onDefault.requests.map(\.path) == ["/v1/rules/com.spotify.client/destinations/default"])
        #expect(plan.message == "Spotify unmuted on Desk Speakers.")
    }
}

struct RoutePlanTests {
    let pods = API.Destination.fixture("AirPods Pro", uid: "pods")
    let desk = API.Destination.fixture("Desk Speakers", uid: "desk")
    let podsTarget = DeviceTarget.device(uid: "pods", name: "AirPods Pro")
    let deskTarget = DeviceTarget.device(uid: "desk", name: "Desk Speakers")
    let tvTarget = DeviceTarget.device(uid: "tv", name: "AirPlay TV")

    func app(_ destinations: [API.Destination]?) -> AppTarget {
        AppTarget(bundleId: "com.spotify.client", name: "Spotify",
                  rule: destinations.map { .fixture("com.spotify.client", appName: "Spotify", destinations: $0) })
    }

    func putMain(_ uid: String) -> PlannedRequest.Action {
        .putRule(bundleId: "com.spotify.client", API.PutRule(deviceUID: uid, followsSystemDefault: nil, appName: "Spotify", volume: nil, muted: nil))
    }

    @Test func aNewRule() {
        let plan = RoutePlan.route(app(nil), to: podsTarget, add: false)
        #expect(plan.requests.map(\.action) == [putMain("pods")])
        #expect(plan.message == "Spotify now plays on AirPods Pro.")
    }

    @Test func aNewRuleFollowingTheDefault() {
        let plan = RoutePlan.route(app(nil), to: .systemDefault(currentName: "MacBook Pro Speakers"), add: false)
        #expect(plan.requests.map(\.action) == [.putRule(bundleId: "com.spotify.client", API.PutRule(deviceUID: nil, followsSystemDefault: true,
                                                                     appName: "Spotify", volume: nil, muted: nil))])
        #expect(plan.message == "Spotify now plays on the system default (MacBook Pro Speakers).")
    }

    @Test func replacingSwitchesTheMainDeviceFirstThenRemovesTheRest() {
        let plan = RoutePlan.route(app([desk, pods]), to: tvTarget, add: false)
        #expect(plan.requests.map(\.action) == [putMain("tv"), .deleteDestination(bundleId: "com.spotify.client", device: "pods")])
        #expect(plan.message == "Spotify now plays only on AirPlay TV.")
    }

    @Test func replacingWithADeviceItAlreadyPlaysOnRemovesTheOthers() {
        let plan = RoutePlan.route(app([desk, pods]), to: podsTarget, add: false)
        #expect(plan.requests.map(\.action) == [.deleteDestination(bundleId: "com.spotify.client", device: "desk")])
    }

    @Test func routingWhereItAlreadyOnlyPlaysChangesNothing() {
        let plan = RoutePlan.route(app([pods]), to: podsTarget, add: false)
        #expect(plan.requests.isEmpty)
        #expect(plan.message == "Spotify already plays on AirPods Pro.")
    }

    @Test func addAddsADestination() {
        let plan = RoutePlan.route(app([pods]), to: deskTarget, add: true)
        #expect(plan.requests.map(\.action) == [.putDestination(bundleId: "com.spotify.client", device: "desk", API.PutDestination(volume: nil, muted: nil))])
        #expect(plan.message == "Spotify now also plays on Desk Speakers.")
        #expect(RoutePlan.route(app([pods]), to: podsTarget, add: true).requests.isEmpty)
    }

    @Test func unrouteTheWholeRuleOrOneDevice() {
        #expect(RoutePlan.unroute(app([pods, desk]), destination: nil).requests.map(\.action) == [.deleteRule(bundleId: "com.spotify.client")])
        let one = RoutePlan.unroute(app([pods, desk]), destination: desk)
        #expect(one.requests.map(\.action) == [.deleteDestination(bundleId: "com.spotify.client", device: "desk")])
        #expect(one.message == "Spotify no longer plays on Desk Speakers.")
        #expect(RoutePlan.unroute(app([pods]), destination: pods).message == "Spotify plays on the system default again.")
        #expect(RoutePlan.unroute(app(nil), destination: nil) == Plan(requests: [], message: "Spotify isn't routed."))
    }

    @Test func uidsArePercentEncodedInPaths() {
        let uid = "AppleUSBAudioEngine:Apple, Inc.:EarPods:1"
        let plan = RoutePlan.route(app([pods]), to: .device(uid: uid, name: "EarPods"), add: true)
        #expect(plan.requests[0].path
            == "/v1/rules/com.spotify.client/destinations/AppleUSBAudioEngine%3AApple%2C%20Inc.%3AEarPods%3A1")
    }
}

struct RequestSenderTests {
    let requests = ["AirPods Pro", "Desk Speakers", "AirPlay TV"].map {
        PlannedRequest(action: .deleteDestination(bundleId: "x.y", device: $0), label: $0)
    }

    @Test func aFailureAfterSomeChangesSaysWhatWasDone() {
        var sent: [String] = []
        let sender = RequestSender { (request) throws(APIClient.Failure) in
            if request.label == "Desk Speakers" { throw .api(status: 500, code: "save_failed", message: "settings.json couldn't be written") }
            sent.append(request.label)
        }
        #expect(throws: CLIError.failed("settings.json couldn't be written (already done: AirPods Pro; not done: Desk Speakers and AirPlay TV)")) {
            try sender.run(requests)
        }
        #expect(sent == ["AirPods Pro"])
    }

    @Test func aFailureOnTheFirstIsJustTheFailure() {
        let sender = RequestSender { (_) throws(APIClient.Failure) in throw .notRunning }
        #expect(throws: APIClient.Failure.notRunning) { try sender.run(requests) }
    }
}
