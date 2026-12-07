import CoreAudio
import Testing
@testable import AudioRouter

struct AudioDeviceTests {
    // MARK: Filter (pure)

    @Test func listsAPlainOutputDevice() {
        #expect(AudioDevice.shouldList(name: "EarPods", isAggregate: false, isHidden: false, outputStreamCount: 1))
    }

    @Test func skipsInputOnlyDevices() {
        #expect(!AudioDevice.shouldList(name: "MacBook Pro Microphone", isAggregate: false, isHidden: false,
                                        outputStreamCount: 0))
    }

    @Test func skipsHiddenDevices() {
        #expect(!AudioDevice.shouldList(name: "Utility", isAggregate: false, isHidden: true, outputStreamCount: 1))
    }

    @Test func skipsOurOwnAggregatesButKeepsUserAggregates() {
        #expect(!AudioDevice.shouldList(name: "AudioRouter-com.apple.Music", isAggregate: true, isHidden: false,
                                        outputStreamCount: 1))
        #expect(AudioDevice.shouldList(name: "Multi-Output Device", isAggregate: true, isHidden: false,
                                       outputStreamCount: 1))
        // Only *aggregates* with our prefix are ours; a real device with an unlucky name stays.
        #expect(AudioDevice.shouldList(name: "AudioRouter-ish Speaker", isAggregate: false, isHidden: false,
                                       outputStreamCount: 1))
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
        let devices = try AudioDevice.currentOutputDevices()
        let defaultUID = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()

        #expect(devices.contains { $0.uid == defaultUID })
        #expect(devices.allSatisfy { $0.outputChannels > 0 })
        #expect(Set(devices.map(\.uid)).count == devices.count, "UIDs must be unique")
    }

    @Test func deviceIDForUIDRoundTrips() throws {
        let device = try #require(try AudioDevice.currentOutputDevices().first)
        #expect(try AudioObjectID.deviceID(forUID: device.uid) == device.objectID)
        #expect(try AudioObjectID.deviceID(forUID: "no-such-device-uid") == nil)
    }
}
