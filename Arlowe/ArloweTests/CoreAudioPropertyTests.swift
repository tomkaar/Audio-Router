import CoreAudio
import Testing
@testable import Arlowe
@testable import ArloweAudio
@testable import ArloweCore

/// These run against this Mac's real HAL. They only rely on things every Mac has: the system object and a default
/// output device.
struct CoreAudioPropertyTests {
    private func defaultOutputDevice() throws -> AudioDeviceID {
        try AudioObjectID.system.read(kAudioHardwarePropertyDefaultOutputDevice)
    }

    @Test func deviceListIsNotEmpty() throws {
        let devices: [AudioDeviceID] = try AudioObjectID.system.readArray(kAudioHardwarePropertyDevices)
        #expect(!devices.isEmpty)
        #expect(devices.allSatisfy { $0.isValid })
    }

    @Test func defaultOutputDeviceHasUIDNameAndOutputStreams() throws {
        let device = try defaultOutputDevice()
        #expect(device.isValid)
        #expect(!(try device.readString(kAudioDevicePropertyDeviceUID).isEmpty))
        #expect(!(try device.readString(kAudioObjectPropertyName).isEmpty))
        #expect(try device.readBool(kAudioDevicePropertyDeviceIsAlive))

        let outputStreams: [AudioStreamID] = try device.readArray(kAudioDevicePropertyStreams, scope: .output)
        #expect(!outputStreams.isEmpty)
    }

    @Test func uidTranslatesBackToTheSameDevice() throws {
        let device = try defaultOutputDevice()
        let uid = try device.readString(kAudioDevicePropertyDeviceUID)

        let translated: AudioDeviceID = try AudioObjectID.system.read(
            kAudioHardwarePropertyTranslateUIDToDevice, qualifier: uid as CFString
        )
        #expect(translated == device)
    }

    @Test func unknownUIDTranslatesToUnknownObject() throws {
        let translated: AudioDeviceID = try AudioObjectID.system.read(
            kAudioHardwarePropertyTranslateUIDToDevice, qualifier: "no-such-device-uid" as CFString
        )
        #expect(translated == .unknown)
    }

    @Test func readingFromUnknownObjectThrowsADescriptiveError() {
        let error = #expect(throws: CoreAudioError.self) {
            try AudioObjectID.unknown.readString(kAudioObjectPropertyName)
        }
        #expect(error?.status == kAudioHardwareBadObjectError)
        #expect(error?.description == "read 'lnam' on object 0 failed: '!obj' (560947818)")
    }

    @Test func readingWithTheWrongSizeIsRejected() {
        // The default output device is a 4-byte AudioDeviceID. Reading it as an 8-byte Float64 must fail rather than
        // return half garbage.
        #expect(throws: CoreAudioError.self) {
            try AudioObjectID.system.read(kAudioHardwarePropertyDefaultOutputDevice, as: Float64.self)
        }
    }

    @Test func listenerRegistersAndCancelsMoreThanOnce() throws {
        let listener = try PropertyListener(objectID: .system, selector: kAudioHardwarePropertyDevices, queue: .main) {}
        listener.cancel()
        listener.cancel()
    }

    @Test func fourCharCodeRendering() {
        #expect(fourCharCode(kAudioDevicePropertyDeviceUID) == "uid ")
        #expect(CoreAudioError.describe(-50) == "-50")
    }
}
