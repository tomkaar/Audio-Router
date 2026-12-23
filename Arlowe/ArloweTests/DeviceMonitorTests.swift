import CoreAudio
import Testing
@testable import Arlowe

private func device(_ uid: String, id: AudioDeviceID = 1) -> AudioDevice {
    AudioDevice(uid: uid, objectID: id, name: uid, transport: .usb, outputChannels: 2)
}

struct DeviceListDiffTests {
    @Test func detectsAddedAndRemovedByUID() {
        let diff = DeviceListDiff(old: [device("speakers"), device("earpods")],
                                  new: [device("speakers"), device("airpods")])
        #expect(diff.added.map(\.uid) == ["airpods"])
        #expect(diff.removed.map(\.uid) == ["earpods"])
    }

    @Test func aNewObjectIDForTheSameUIDIsNotAChange() {
        // Reconnecting can hand out a new AudioDeviceID; identity is the UID.
        let diff = DeviceListDiff(old: [device("earpods", id: 73)], new: [device("earpods", id: 91)])
        #expect(diff.isEmpty)
    }
}

/// Small reference box so the debounced closures can count without capturing a mutable local.
@MainActor private final class Counter {
    var value = 0
}

@MainActor
struct DebouncerTests {
    @Test func aBurstRunsTheActionOnce() async throws {
        let debouncer = Debouncer(delay: .milliseconds(30))
        let counter = Counter()
        for _ in 0..<5 { debouncer.schedule { counter.value += 1 } }

        #expect(await waitUntil { counter.value >= 1 })
        try await Task.sleep(for: .milliseconds(100))   // room for (wrong) extra runs to show up
        #expect(counter.value == 1)
    }

    @Test func callsFarApartEachRun() async throws {
        let debouncer = Debouncer(delay: .milliseconds(20))
        let counter = Counter()
        debouncer.schedule { counter.value += 1 }
        #expect(await waitUntil { counter.value == 1 })
        // Scheduled after the first one ran: a separate burst, so it runs too.
        debouncer.schedule { counter.value += 1 }
        #expect(await waitUntil { counter.value == 2 })
    }

    @Test func cancelPreventsTheAction() async throws {
        let debouncer = Debouncer(delay: .milliseconds(20))
        let counter = Counter()
        debouncer.schedule { counter.value += 1 }
        debouncer.cancel()

        try await Task.sleep(for: .milliseconds(150))
        #expect(counter.value == 0)
    }
}

@MainActor
struct DeviceMonitorTests {
    @Test func startReadsDevicesAndTheDefaultOutput() throws {
        let monitor = DeviceMonitor()
        monitor.start()
        defer { monitor.stop() }

        #expect(monitor.isRunning)
        #expect(!monitor.devices.isEmpty)
        let defaultUID = try #require(monitor.defaultOutputUID)
        #expect(monitor.device(withUID: defaultUID) != nil)
        #expect(monitor.lastError == nil)
    }

    /// Inputs come from the same scan: the default input is listed, and each input is found by its UID.
    @Test func startReadsInputsAndTheDefaultInput() throws {
        let monitor = DeviceMonitor()
        monitor.start()
        defer { monitor.stop() }
        guard let defaultUID = monitor.defaultInputUID else { return }  // a Mac without any input (a Mac mini)
        let input = try #require(monitor.inputDevice(withUID: defaultUID))
        #expect(input.inputChannels > 0)
        #expect(monitor.anyDevice(withUID: defaultUID)?.uid == defaultUID)
    }

    /// Setting the default output resolves the UID the same way, with its own writer (a recorder here: a test must
    /// never change the real output). A UID that isn't a connected output writes nothing.
    @Test func setDefaultOutputWritesTheResolvedDevice() throws {
        var written: [AudioDeviceID] = []
        var inputsWritten: [AudioDeviceID] = []
        let monitor = DeviceMonitor(writeDefaultInput: { inputsWritten.append($0) },
                                    writeDefaultOutput: { written.append($0) })
        monitor.start()
        defer { monitor.stop() }
        guard let output = monitor.systemDevices.first else { return }

        try monitor.setDefaultOutput(uid: output.uid)
        #expect(written == [try #require(try AudioObjectID.deviceID(forUID: output.uid))])
        #expect(inputsWritten.isEmpty)

        #expect(throws: DefaultOutputError.notConnected("no-such-output")) {
            try monitor.setDefaultOutput(uid: "no-such-output")
        }
        if let inputOnly = monitor.systemInputDevices.first(where: { monitor.device(withUID: $0.uid) == nil }) {
            #expect(throws: DefaultOutputError.notConnected(inputOnly.uid)) {
                try monitor.setDefaultOutput(uid: inputOnly.uid)  // the microphone isn't an output
            }
        }
        #expect(written.count == 1)
    }

    /// Setting the default input resolves the UID to the device's current ID and hands it to the writer (a recorder
    /// here: a test must never change the real input). A UID that isn't a connected input writes nothing.
    @Test func setDefaultInputWritesTheResolvedDevice() throws {
        var written: [AudioDeviceID] = []
        let monitor = DeviceMonitor(writeDefaultInput: { written.append($0) })
        monitor.start()
        defer { monitor.stop() }
        guard let input = monitor.systemInputDevices.first else { return }

        try monitor.setDefaultInput(uid: input.uid)
        #expect(written == [try #require(try AudioObjectID.deviceID(forUID: input.uid))])

        #expect(throws: DefaultInputError.notConnected("no-such-input")) {
            try monitor.setDefaultInput(uid: "no-such-input")
        }
        if let outputOnly = monitor.systemDevices.first(where: { $0.inputChannels == 0 }) {
            #expect(throws: DefaultInputError.notConnected(outputOnly.uid)) {
                try monitor.setDefaultInput(uid: outputOnly.uid)  // the speakers aren't an input
            }
        }
        #expect(written.count == 1)
    }

    /// Inputs carry the user's names too (one name per UID, shared with the device's output), sorted by them.
    @Test func inputsCarryCustomNames() throws {
        let monitor = DeviceMonitor(customName: { _ in "AAAA Mic" })
        monitor.start()
        defer { monitor.stop() }
        guard let input = monitor.systemInputDevices.first else { return }
        #expect(monitor.inputDevice(withUID: input.uid)?.name == "AAAA Mic")
        #expect(monitor.inputDevices.allSatisfy { $0.name == "AAAA Mic" })
        #expect(monitor.systemInputDevices.first?.name == input.systemName)
    }

    @Test func stopStopsListening() {
        let monitor = DeviceMonitor()
        monitor.start()
        monitor.stop()
        #expect(!monitor.isRunning)
    }
}
