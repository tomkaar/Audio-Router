import Testing

/// The `inputs` group (step 15.2).
struct InputsTests {
    let mic = API.Device.fixture("MacBook Pro Microphone", uid: "mic", transport: "built-in", isDefault: true, volume: 0.6)
    let pods = API.Device.fixture("EarPods", uid: "pods:2", volume: 0.4, muted: true)
    let interface = API.Device.fixture("Scarlett 2i2", uid: "scarlett", isHidden: true)

    // MARK: Selection and list

    @Test func listLeavesHiddenInputsOutUnlessDefaultOrAll() {
        let state = API.State.fixture(inputDevices: [pods, interface, mic])
        #expect(InputsSelection.inputs(in: state, all: false).map(\.name) == ["MacBook Pro Microphone", "EarPods"])
        #expect(InputsSelection.inputs(in: state, all: true).map(\.name)
            == ["MacBook Pro Microphone", "EarPods", "Scarlett 2i2"])

        let hiddenDefault = API.Device.fixture("Scarlett 2i2", uid: "scarlett", isDefault: true, isHidden: true)
        #expect(InputsSelection.inputs(in: .fixture(inputDevices: [pods, hiddenDefault]), all: false).map(\.name)
            == ["Scarlett 2i2", "EarPods"])
    }

    @Test func theTableShowsLevelTypeAndRole() {
        let lines = InputsListView.lines([mic, pods, interface], style: .plain)
        #expect(lines[0].hasPrefix("INPUT"))
        #expect(lines[1].contains("60%") && lines[1].contains("built-in") && lines[1].contains("default"))
        #expect(lines[2].contains("muted"))
        #expect(lines[3].contains("hidden"))
        #expect(InputsListView.lines([], style: .plain) == ["No input devices."])
    }

    // MARK: Matching

    @Test func defaultIsTheCurrentDefaultInput() throws {
        let state = API.State.fixture(inputDevices: [mic, pods])
        #expect(try Targets.inputDevice("default", in: state) == mic)
        #expect(try Targets.inputDevice("ear", in: state) == pods)
        #expect(throws: CLIError.notFound("There's no default input device right now.")) {
            try Targets.inputDevice("default", in: .fixture(inputDevices: [pods]))
        }
    }

    @Test func anUnknownInputListsTheInputs() {
        #expect(throws: CLIError.notFound("No input named \"blue\". Inputs: MacBook Pro Microphone, EarPods and default.")) {
            try Targets.inputDevice("blue", in: .fixture(inputDevices: [mic, pods]))
        }
    }

    // MARK: Plans

    @Test func volumeNeverUnmutesAMic() {
        let muted = InputPlan.level(.volume(0.5), input: pods)
        #expect(muted.requests.map(\.action) == [.putInputVolume(uid: "pods:2", API.PutVolume(volume: 0.5, muted: nil))])
        #expect(muted.requests[0].path == "/v1/input-devices/pods%3A2/volume")
        #expect(muted.message == "EarPods set to 50% (still muted).")
        #expect(InputPlan.level(.volume(0.5), input: mic).message == "MacBook Pro Microphone set to 50%.")
    }

    @Test func muteAndUnmuteAreTheirOwnCommands() {
        #expect(InputPlan.level(.mute, input: mic).requests.map(\.action)
            == [.putInputVolume(uid: "mic", API.PutVolume(volume: nil, muted: true))])
        #expect(InputPlan.level(.unmute, input: pods).requests.map(\.action)
            == [.putInputVolume(uid: "pods:2", API.PutVolume(volume: nil, muted: false))])
        #expect(InputPlan.level(.unmute, input: pods).message == "EarPods unmuted.")
    }

    @Test func makeDefault() {
        let plan = InputPlan.makeDefault(pods)
        #expect(plan.requests.map(\.action) == [.putDefaultInput(API.PutDefaultInput(deviceUID: "pods:2"))])
        #expect(plan.requests[0].path == "/v1/default-input")
        #expect(plan.message == "EarPods is now the default input.")
        #expect(InputPlan.makeDefault(mic) == Plan(requests: [], message: "MacBook Pro Microphone already is the default input."))
    }

    @Test func hidingAnInputUsesTheInputList() {
        let plan = HidePlan.hide(uid: mic.uid, name: mic.name, isHidden: false, side: .input, inUse: mic.isDefault)
        #expect(plan.requests[0].path == "/v1/hidden-inputs/mic")
        #expect(plan.message == "MacBook Pro Microphone is hidden. It stays listed while something uses it.")
    }

    // MARK: Completion and parsing

    @Test func completionOffersListedInputsThenDefault() {
        let state = API.State.fixture(inputDevices: [pods, interface, mic])
        #expect(Completions.inputNames(in: state, includingDefault: true) == ["MacBook Pro Microphone", "EarPods", "default"])
        #expect(Completions.inputNames(in: state, includingDefault: false) == ["MacBook Pro Microphone", "EarPods"])
    }

    @Test func everyInputCommandParses() throws {
        #expect(try ArloweCommand.parseAsRoot(["inputs", "list", "--all", "--json"]) is Inputs.List)
        #expect((try ArloweCommand.parseAsRoot(["inputs", "default", "ear"]) as? Inputs.Default)?.input == "ear")
        #expect((try ArloweCommand.parseAsRoot(["inputs", "volume", "default", "40%"]) as? Inputs.Volume)?.volume.fraction == 0.4)
        #expect(try ArloweCommand.parseAsRoot(["inputs", "mute", "mic"]) is Inputs.Mute)
        #expect(try ArloweCommand.parseAsRoot(["inputs", "unmute", "mic"]) is Inputs.Unmute)
        #expect(try ArloweCommand.parseAsRoot(["inputs", "hide", "mic"]) is Inputs.Hide)
        #expect(try ArloweCommand.parseAsRoot(["inputs", "show", "mic"]) is Inputs.Show)
        #expect((try ArloweCommand.parseAsRoot(["inputs", "rename", "mic", "Desk Mic"]) as? Inputs.Rename)?.name == "Desk Mic")
    }
}
