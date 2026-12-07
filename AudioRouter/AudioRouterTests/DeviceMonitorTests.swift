import CoreAudio
import Testing
@testable import AudioRouter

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

    @Test func stopStopsListening() {
        let monitor = DeviceMonitor()
        monitor.start()
        monitor.stop()
        #expect(!monitor.isRunning)
    }
}
