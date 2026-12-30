import Testing
@testable import Arlowe
@testable import ArloweCore

/// The devices as the app shows them: the monitor's, under the user's names.
@MainActor
struct AudioDevicesTests {
    let monitor = FakeDeviceMonitor()
    private var speakers: AudioDevice { FakeDeviceMonitor.speakers }
    private var microphone: AudioDevice { FakeDeviceMonitor.microphone }
    private var earpods: AudioDevice { FakeDeviceMonitor.earpods }

    private func devices(names: [String: String] = [:]) -> AudioDevices {
        AudioDevices(monitor: monitor) { names[$0] }
    }

    @Test func devicesAreSortedByTheNameShown() {
        #expect(devices().devices.map(\.name) == ["EarPods", "MacBook Pro Speakers"])
        let renamed = devices(names: [speakers.uid: "Desk"])
        #expect(renamed.devices.map(\.name) == ["Desk", "EarPods"])
        #expect(renamed.device(withUID: speakers.uid)?.systemName == "MacBook Pro Speakers")
        #expect(renamed.systemDevices.map(\.name) == ["EarPods", "MacBook Pro Speakers"])
    }

    /// One name per UID: a headset's microphone side has it too.
    @Test func aNameCoversBothDirections() {
        let renamed = devices(names: [earpods.uid: "ZZ Pods"])
        #expect(renamed.device(withUID: earpods.uid)?.name == "ZZ Pods")
        #expect(renamed.inputDevice(withUID: earpods.uid)?.name == "ZZ Pods")
        #expect(renamed.inputDevices.map(\.name) == ["MacBook Pro Microphone", "ZZ Pods"])
    }

    @Test func lookupsKeepTheDirectionsApart() {
        #expect(devices().device(withUID: microphone.uid) == nil)
        #expect(devices().inputDevice(withUID: speakers.uid) == nil)
        #expect(devices().anyDevice(withUID: microphone.uid) == microphone)
        #expect(devices().anyDevice(withUID: speakers.uid) == speakers)
        #expect(devices().anyDevice(withUID: "Unplugged") == nil)
    }

    /// Only a connected output can become the default output; anything else never reaches the monitor.
    @Test func setDefaultOutput() throws {
        try devices().setDefaultOutput(uid: earpods.uid)
        #expect(devices().defaultOutputUID == earpods.uid)
        for uid in ["Unplugged", microphone.uid] {
            #expect(throws: DefaultOutputError.notConnected(uid)) { try devices().setDefaultOutput(uid: uid) }
        }
        #expect(monitor.defaultOutputsSet == [earpods.uid])
        #expect(monitor.defaultInputsSet.isEmpty)
    }

    @Test func setDefaultInput() throws {
        try devices().setDefaultInput(uid: microphone.uid)
        #expect(devices().defaultInputUID == microphone.uid)
        for uid in ["Unplugged", speakers.uid] {
            #expect(throws: DefaultInputError.notConnected(uid)) { try devices().setDefaultInput(uid: uid) }
        }
        #expect(monitor.defaultInputsSet == [microphone.uid])
        #expect(monitor.defaultOutputsSet.isEmpty)
    }
}
