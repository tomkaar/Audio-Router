import Testing

struct DevicePlanTests {
    let earPods = API.Device.fixture("EarPods", uid: "pods", volume: 0.3, muted: false)
    let mutedPods = API.Device.fixture("EarPods", uid: "pods", volume: 0.3, muted: true)
    let hdmi = API.Device.fixture("LG ULTRAGEAR", uid: "lg", volume: 0.5, muted: nil)  // no mute control
    let speakers = API.Device.fixture("MacBook Pro Speakers", uid: "spk", isDefault: true)

    @Test func volumeUnmutesOnlyAMutedDevice() {
        let muted = DevicePlan.level(.volume(0.4), device: mutedPods)
        #expect(muted.requests.map(\.action) == [.putDeviceVolume(uid: "pods", API.PutVolume(volume: 0.4, muted: false))])
        #expect(muted.message == "EarPods set to 40% (unmuted).")

        let playing = DevicePlan.level(.volume(0.4), device: earPods)
        #expect(playing.requests.map(\.action) == [.putDeviceVolume(uid: "pods", API.PutVolume(volume: 0.4, muted: nil))])
        #expect(playing.message == "EarPods set to 40%.")

        // Can't mute: never told to unmute, which it would refuse.
        #expect(DevicePlan.level(.volume(0.4), device: hdmi).requests.map(\.action)
            == [.putDeviceVolume(uid: "lg", API.PutVolume(volume: 0.4, muted: nil))])
    }

    @Test func muteAndUnmute() {
        let mute = DevicePlan.level(.mute, device: earPods)
        #expect(mute.requests.map(\.action) == [.putDeviceVolume(uid: "pods", API.PutVolume(volume: nil, muted: true))])
        #expect(mute.requests[0].path == "/v1/devices/pods/volume")
        #expect(mute.message == "EarPods muted.")
        #expect(DevicePlan.level(.unmute, device: mutedPods).message == "EarPods unmuted.")
    }

    @Test func makeDefault() {
        let plan = DevicePlan.makeDefault(earPods)
        #expect(plan.requests.map(\.action) == [.putDefaultOutput(API.PutDefaultOutput(deviceUID: "pods"))])
        #expect(plan.requests[0].path == "/v1/default-output")
        #expect(plan.message == "EarPods is now the default output.")
        #expect(DevicePlan.makeDefault(speakers) == Plan(requests: [], message: "MacBook Pro Speakers already is the default output."))
    }

    @Test func defaultMeansTheCurrentDefaultDevice() throws {
        let state = API.State.fixture(devices: [earPods, speakers])
        #expect(try Targets.outputDevice("default", in: state) == speakers)
        #expect(try Targets.outputDevice("earp", in: state) == earPods)
        #expect(throws: CLIError.notFound("There's no default output device right now.")) {
            try Targets.outputDevice("default", in: .fixture(devices: [earPods]))
        }
    }
}

struct VersionGateTests {
    @Test func aMissingRouteMeansTheAppIsOlder() {
        let error = VersionGate.explain(.api(status: 404, code: "not_found", message: "No route for PUT /v1/default-output"),
                                        appVersion: "0.4.1", cliVersion: "0.5.0")
        #expect(error as? CLIError == .failed("This needs a newer Arlowe Audio Router than the one running (0.4.1; arlowe is 0.5.0). Update the app, or restart it if you just did."))
    }

    @Test func twoBuildsOfTheSameVersionAreOlderAndNewerBuilds() {
        let error = VersionGate.explain(.api(status: 404, code: "not_found", message: "No route"),
                                        appVersion: "0.1.0", cliVersion: "0.1.0")
        #expect(error as? CLIError == .failed("This needs a newer build of Arlowe Audio Router than the one running (0.1.0). Update the app, or restart it if you just did."))
    }

    @Test func otherFailuresPassThrough() {
        let missingDevice = APIClient.Failure.api(status: 404, code: "device_not_found", message: "No connected output device")
        #expect(VersionGate.explain(missingDevice, appVersion: "0.4.1") as? APIClient.Failure == missingDevice)
        #expect(VersionGate.explain(.notRunning, appVersion: "0.4.1") as? APIClient.Failure == .notRunning)
    }
}

struct DeviceCommandParsingTests {
    @Test func deviceCommands() throws {
        let volume = try #require(try ArloweCommand.parseAsRoot(["devices", "volume", "default", "30"]) as? Devices.Volume)
        #expect(volume.device == "default" && volume.volume.value == 30)
        #expect(try ArloweCommand.parseAsRoot(["devices", "default", "AirPods Pro"]) is Devices.Default)
        #expect(try ArloweCommand.parseAsRoot(["devices", "mute", "earpods"]) is Devices.Mute)
        #expect(try ArloweCommand.parseAsRoot(["devices", "unmute", "earpods"]) is Devices.Unmute)
    }
}
