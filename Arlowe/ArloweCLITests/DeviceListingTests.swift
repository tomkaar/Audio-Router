import ArgumentParser
import Testing

/// `devices hide | show | rename` (step 15.1): the plans, finding hidden devices, the arguments.
struct HidePlanTests {
    @Test func hideSendsAPutWithoutBodyAndSaysWhenItStaysListed() {
        let plan = HidePlan.hide(uid: "lg", name: "LG ULTRAGEAR", isHidden: false, side: .output, inUse: false)
        #expect(plan.requests.map(\.action) == [.putHidden(.output, uid: "lg")])
        #expect(plan.requests[0].method == "PUT" && plan.requests[0].path == "/v1/hidden-devices/lg")
        #expect(plan.message == "LG ULTRAGEAR is hidden.")

        let used = HidePlan.hide(uid: "pods", name: "EarPods", isHidden: false, side: .output, inUse: true)
        #expect(used.message == "EarPods is hidden. It stays listed while something uses it.")
    }

    @Test func hidingAHiddenDeviceChangesNothing() {
        #expect(HidePlan.hide(uid: "lg", name: "LG", isHidden: true, side: .output, inUse: false)
            == Plan(requests: [], message: "LG already is hidden."))
    }

    @Test func showDeletesAndInputsUseTheirOwnList() {
        let plan = HidePlan.show(ListedDevice(uid: "mic:1", name: "Mic", isHidden: true), side: .input)
        #expect(plan.requests[0].method == "DELETE")
        #expect(plan.requests[0].path == "/v1/hidden-inputs/mic%3A1")
        #expect(plan.message == "Mic is shown again.")
        #expect(HidePlan.show(ListedDevice(uid: "x", name: "X", isHidden: false), side: .output)
            == Plan(requests: [], message: "X isn't hidden."))
    }
}

struct RenamePlanTests {
    let pods = API.Device.fixture("EarPods", uid: "pods")
    let renamed = API.Device.fixture("Desk Buds", uid: "pods", systemName: "EarPods")

    @Test func renameSendsTheTrimmedName() {
        let plan = RenamePlan.rename(pods, to: "  Desk Buds ")
        #expect(plan.requests.map(\.action) == [.putDeviceName(uid: "pods", API.PutDeviceName(name: "Desk Buds"))])
        #expect(plan.requests[0].path == "/v1/devices/pods/name")
        #expect(plan.message == "EarPods is now called Desk Buds.")
        #expect(RenamePlan.rename(renamed, to: "Desk Buds") == Plan(requests: [], message: "Desk Buds already is called that."))
    }

    @Test func resetDeletesTheNameOnlyWhenThereIsOne() {
        let plan = RenamePlan.reset(renamed)
        #expect(plan.requests.map(\.action) == [.deleteDeviceName(uid: "pods")])
        #expect(plan.requests[0].method == "DELETE")
        #expect(plan.message == "Desk Buds is called EarPods again (macOS's name).")
        #expect(RenamePlan.reset(pods) == Plan(requests: [], message: "EarPods already has macOS's name."))
    }

    @Test(arguments: ["", "   ", "EarPods"])
    func aBlankNameOrMacOSsOwnIsAReset(name: String) {
        #expect(RenamePlan.rename(renamed, to: name) == RenamePlan.reset(renamed))
    }
}

struct ListedDeviceTests {
    let speakers = API.Device.fixture("MacBook Pro Speakers", uid: "spk", isDefault: true)
    let monitor = API.Device.fixture("LG ULTRAGEAR", uid: "lg", isHidden: true)
    let hiddenMonitor = API.HiddenDevice.fixture("LG ULTRAGEAR", uid: "lg", connected: true)
    let airPods = API.HiddenDevice.fixture("AirPods Pro", uid: "air")  // unplugged

    @Test func findsConnectedAndUnpluggedHiddenDevices() throws {
        let devices = [speakers, monitor], hidden = [hiddenMonitor, airPods]
        #expect(try Targets.listedDevice("lg", devices: devices, hidden: hidden, kind: "device")
            == ListedDevice(uid: "lg", name: "LG ULTRAGEAR", isHidden: true))
        #expect(try Targets.listedDevice("airpods pro", devices: devices, hidden: hidden, kind: "device")
            == ListedDevice(uid: "air", name: "AirPods Pro", isHidden: true))
        #expect(try Targets.listedDevice("mac", devices: devices, hidden: hidden, kind: "device")
            == ListedDevice(uid: "spk", name: "MacBook Pro Speakers", isHidden: false))
    }

    @Test func anUnknownNameListsWhatIsHidden() {
        #expect(throws: CLIError.notFound("No device named \"sony\". Hidden: LG ULTRAGEAR and AirPods Pro (unplugged).")) {
            try Targets.listedDevice("sony", devices: [speakers, monitor], hidden: [hiddenMonitor, airPods], kind: "device")
        }
        #expect(throws: CLIError.notFound("No input named \"sony\". No input is hidden.")) {
            try Targets.listedDevice("sony", devices: [speakers], hidden: [], kind: "input")
        }
    }

    @Test func anUnpluggedDeviceWithoutANameIsFoundByUID() throws {
        let nameless = API.HiddenDevice.fixture(nil, uid: "1E6DD35B")
        #expect(try Targets.listedDevice("1e6dd35b", devices: [], hidden: [nameless], kind: "device")
            == ListedDevice(uid: "1E6DD35B", name: "1E6DD35B", isHidden: true))
        #expect(Completions.hiddenNames([nameless, airPods]) == ["1E6DD35B", "AirPods Pro"])
    }
}

struct DeviceListingParsingTests {
    @Test func renameTakesANameOrReset() throws {
        let rename = try #require(try ArloweCommand.parseAsRoot(["devices", "rename", "earpods", "Desk Buds"]) as? Devices.Rename)
        #expect(rename.device == "earpods" && rename.name == "Desk Buds" && !rename.reset)
        let reset = try #require(try ArloweCommand.parseAsRoot(["devices", "rename", "earpods", "--reset"]) as? Devices.Rename)
        #expect(reset.name == nil && reset.reset)
    }

    @Test(arguments: [
        ["devices", "rename", "earpods"],
        ["devices", "rename", "earpods", "Desk", "--reset"],
        ["devices", "rename", "earpods", String(repeating: "x", count: 101)],
    ])
    func renameRefusesBothNeitherOrTooLong(arguments: [String]) {
        #expect(ArloweCommand.exitCode(for: catchError { try ArloweCommand.parseAsRoot(arguments) }) == .validationFailure)
    }

    @Test func hideAndShowTakeADevice() throws {
        #expect((try ArloweCommand.parseAsRoot(["devices", "hide", "lg"]) as? Devices.Hide)?.device == "lg")
        #expect((try ArloweCommand.parseAsRoot(["devices", "show", "lg"]) as? Devices.Show)?.device == "lg")
    }

    private func catchError(_ body: () throws -> Any) -> any Error {
        do { _ = try body(); return CleanExit.message("no error") } catch { return error }
    }
}
