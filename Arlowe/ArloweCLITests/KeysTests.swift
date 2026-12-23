import Foundation
import Testing

/// `arlowe keys` (step 15.3).
struct KeysTests {
    let speakers = API.Device.fixture("MacBook Pro Speakers", uid: "spk", isDefault: true)
    let pods = API.Device.fixture("EarPods", uid: "pods")

    func active(_ uid: String = "pods", name: String? = "EarPods", connected: Bool = true, keys: String = "active",
                volume: Double? = 0.3) -> API.ActiveAudioDevice {
        API.ActiveAudioDevice(deviceUID: uid, deviceName: name, isConnected: connected, volume: volume, muted: false,
                              volumeKeys: keys)
    }

    // MARK: Plans

    @Test func setPutsTheDevice() {
        let plan = KeysPlan.set(.device(uid: "pods", name: "EarPods"), in: .fixture(devices: [speakers, pods]))
        #expect(plan.requests.map(\.action) == [.putActiveDevice(API.PutActiveAudioDevice(deviceUID: "pods"))])
        #expect(plan.requests[0].method == "PUT" && plan.requests[0].path == "/v1/active-device")
        #expect(plan.message == "The volume keys now control EarPods.")
    }

    @Test func setToTheSameDeviceChangesNothing() {
        let state = API.State.fixture(devices: [pods], activeAudioDevice: active())
        #expect(KeysPlan.set(.device(uid: "pods", name: "EarPods"), in: state)
            == Plan(requests: [], message: "The volume keys already control EarPods."))
    }

    @Test func setDefaultIsReset() {
        let state = API.State.fixture(devices: [pods], activeAudioDevice: active())
        let plan = KeysPlan.set(.systemDefault(currentName: "MacBook Pro Speakers"), in: state)
        #expect(plan == KeysPlan.reset(in: state))
        #expect(plan.requests.map(\.action) == [.deleteActiveDevice])
        #expect(plan.requests[0].method == "DELETE")
        #expect(plan.message == "The volume keys control the default output again.")
        #expect(KeysPlan.reset(in: .fixture()) == Plan(requests: [], message: "The volume keys already control the default output."))
    }

    @Test(arguments: [
        ("active", true, nil),
        ("active", false, "EarPods is unplugged: until it's back, the keys control the default output."),
        ("needs-accessibility", true,
         "Arlowe Audio Router needs Accessibility to take the keys: System Settings ▸ Privacy & Security ▸ Accessibility."),
        ("tap-failed", true, "macOS refused the key tap, so the keys still control the default output."),
    ] as [(String, Bool, String?)])
    func problemsSayWhyTheKeysArentTaken(keys: String, connected: Bool, problem: String?) {
        #expect(KeysPlan.problem(active(connected: connected, keys: keys)) == problem)
    }

    // MARK: Show

    @Test func showTheDeviceWithItsLevel() {
        #expect(KeysView.lines(.fixture(devices: [pods], activeAudioDevice: active()), style: .plain)
            == ["The volume keys control EarPods (30%)."])
    }

    @Test func showTheDefaultOutputWhenNoneIsSet() {
        #expect(KeysView.lines(.fixture(devices: [speakers, pods]), style: .plain)
            == ["The volume keys control the default output (MacBook Pro Speakers), as macOS does."])
    }

    @Test func showWhyNot() {
        #expect(KeysView.lines(.fixture(activeAudioDevice: active(connected: false, volume: nil)), style: .plain)
            == ["The volume keys are set to EarPods.",
                "EarPods is unplugged: until it's back, the keys control the default output."])
    }

    @Test func jsonSaysNullWhenNoneIsSet() throws {
        let none = String(decoding: try JSONEncoder().encode(KeysView.JSON(activeAudioDevice: nil)), as: UTF8.self)
        #expect(none == #"{"activeAudioDevice":null}"#)
    }

    // MARK: Parsing

    @Test func keysAloneShows() throws {
        #expect(try ArloweCommand.parseAsRoot(["keys"]) is Keys.Show)
        #expect(try ArloweCommand.parseAsRoot(["keys", "--json"]) is Keys.Show)
        #expect((try ArloweCommand.parseAsRoot(["keys", "set", "earpods"]) as? Keys.SetDevice)?.device == "earpods")
        #expect(try ArloweCommand.parseAsRoot(["keys", "reset"]) is Keys.Reset)
    }
}
