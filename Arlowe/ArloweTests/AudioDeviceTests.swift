import CoreAudio
import Testing
@testable import Arlowe
@testable import ArloweAudio
@testable import ArloweCore

struct AudioDeviceTests {
    // MARK: Filter (pure)

    @Test func listsAPlainOutputDevice() {
        #expect(AudioDevice.shouldList(name: "EarPods", isAggregate: false, isHidden: false, streamCount: 1))
    }

    /// Per direction: the MacBook mic has no output streams, so it isn't an output (and the speakers aren't inputs).
    @Test func skipsADirectionWithoutStreams() {
        #expect(!AudioDevice.shouldList(name: "MacBook Pro Microphone", isAggregate: false, isHidden: false,
                                        streamCount: 0))
    }

    @Test func skipsHiddenDevices() {
        #expect(!AudioDevice.shouldList(name: "Utility", isAggregate: false, isHidden: true, streamCount: 1))
    }

    @Test func skipsOurOwnAggregatesButKeepsUserAggregates() {
        #expect(!AudioDevice.shouldList(name: "Arlowe-com.apple.Music", isAggregate: true, isHidden: false,
                                        streamCount: 1))
        #expect(AudioDevice.shouldList(name: "Multi-Output Device", isAggregate: true, isHidden: false,
                                       streamCount: 1))
        // Only *aggregates* with our prefix are ours; a real device with an unlucky name stays.
        #expect(AudioDevice.shouldList(name: "Arlowe-ish Speaker", isAggregate: false, isHidden: false,
                                       streamCount: 1))
    }

    // MARK: Transport

    @Test func transportMapping() {
        #expect(AudioDevice.Transport(rawValue: kAudioDeviceTransportTypeUSB) == .usb)
        #expect(AudioDevice.Transport(rawValue: kAudioDeviceTransportTypeBluetoothLE).isBluetooth)
        #expect(!AudioDevice.Transport(rawValue: kAudioDeviceTransportTypeBuiltIn).isBluetooth)
        #expect(AudioDevice.Transport(rawValue: 0x7A7A7A7A).description == "Other ('zzzz')")
    }

    // MARK: Real HAL

    @Test func currentOutputDevicesIncludeTheDefaultOutput() throws {
        let devices = try AudioDevice.currentDevices().outputs
        let defaultUID = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()

        #expect(devices.contains { $0.uid == defaultUID })
        #expect(devices.allSatisfy { $0.outputChannels > 0 })
        #expect(Set(devices.map(\.uid)).count == devices.count, "UIDs must be unique")
    }

    /// The inputs from the same scan: every one has input channels, the default input is among them (a Mac without
    /// any input has no default either), and an input-only device (the MacBook mic) isn't an output.
    @Test func currentInputDevicesIncludeTheDefaultInput() throws {
        let scan = try AudioDevice.currentDevices()
        #expect(scan.inputs.allSatisfy { $0.inputChannels > 0 })
        #expect(Set(scan.inputs.map(\.uid)).count == scan.inputs.count, "UIDs must be unique")
        if let id = try? AudioObjectID.readDefaultInputDevice(), id.isValid {
            let defaultUID = try id.readDeviceUID()
            #expect(scan.inputs.contains { $0.uid == defaultUID })
        }
        let outputUIDs = Set(scan.outputs.map(\.uid))
        for inputOnly in scan.inputs where inputOnly.outputChannels == 0 {
            #expect(!outputUIDs.contains(inputOnly.uid))
        }
    }

    @Test func deviceIDForUIDRoundTrips() throws {
        let device = try #require(try AudioDevice.currentDevices().outputs.first)
        #expect(try AudioObjectID.deviceID(forUID: device.uid) == device.objectID)
        #expect(try AudioObjectID.deviceID(forUID: "no-such-device-uid") == nil)
    }
}
