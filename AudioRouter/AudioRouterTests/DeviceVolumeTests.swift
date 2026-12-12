import CoreAudio
import Testing
@testable import AudioRouter

/// The real HAL, read only: a test must never change the user's volume (the setters are covered through
/// FakeDeviceVolume).
@MainActor
struct DeviceVolumeTests {
    @Test func readsTheDefaultOutput() throws {
        let current = try #require(CoreAudioDeviceVolume(target: .systemDefault).current)
        #expect(current.deviceUID == (try AudioObjectID.readDefaultOutputDevice().readDeviceUID()))
        #expect(!current.deviceName.isEmpty)
        if let volume = current.volume {
            #expect((0...1).contains(volume))
        }
    }

    /// A `.device` target reads that device by UID: here the default output again, named by its UID.
    @Test func readsADeviceByUIDAndFollowsTargetChanges() throws {
        let uid = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()
        let control = CoreAudioDeviceVolume(target: nil)
        #expect(control.current == nil)

        control.target = .device(uid: uid)
        #expect(control.current?.deviceUID == uid)
        #expect(control.current == CoreAudioDeviceVolume(target: .systemDefault).current)

        control.target = .device(uid: "NoSuchDevice")  // e.g. unplugged
        #expect(control.current == nil)
        #expect(throws: DeviceVolumeError.self) { try control.setVolume(0.5) }  // and nothing was changed
    }
}

struct VolumeKeyTests {
    private let device = DeviceVolume(deviceUID: "d", deviceName: "D", volume: 0.5, muted: false)

    @Test func stepsMoveOneSixteenthOrOneSixtyFourthOnTheGrid() {
        #expect(VolumeKey.step(0.5, up: true, steps: 16) == 9.0 / 16)
        #expect(VolumeKey.step(0.5, up: false, steps: 16) == 7.0 / 16)
        #expect(VolumeKey.step(0.5, up: true, steps: 64) == 33.0 / 64)
        // Between steps (set by a slider): to the next step in that direction, not a full step from where it is.
        #expect(VolumeKey.step(0.52, up: true, steps: 16) == 9.0 / 16)
        #expect(VolumeKey.step(0.52, up: false, steps: 16) == 8.0 / 16)
        // A hair off a step, as Float32 storage gives back: counts as on it.
        #expect(VolumeKey.step(Double(Float32(0.75)) + 0.000_000_1, up: true, steps: 16) == 13.0 / 16)
        // Clamped at the ends.
        #expect(VolumeKey.step(1, up: true, steps: 16) == 1)
        #expect(VolumeKey.step(0, up: false, steps: 16) == 0)
    }

    @Test func upAndDownUnmuteAndMuteToggles() {
        #expect(VolumeKey.up.change(for: device, fine: false) == .init(volume: 9.0 / 16, muted: nil))
        var muted = device
        muted.muted = true
        #expect(VolumeKey.down.change(for: muted, fine: false) == .init(volume: 7.0 / 16, muted: false))
        #expect(VolumeKey.mute.change(for: muted, fine: false) == .init(volume: nil, muted: false))
        #expect(VolumeKey.mute.change(for: device, fine: false) == .init(volume: nil, muted: true))
    }

    /// A device without the control: nil, so the key goes to macOS.
    @Test func keysTheDeviceCantDoAreLeftAlone() {
        let noVolume = DeviceVolume(deviceUID: "hdmi", deviceName: "TV", volume: nil, muted: false)
        #expect(VolumeKey.up.change(for: noVolume, fine: false) == nil)
        #expect(VolumeKey.mute.change(for: noVolume, fine: false) != nil)
        let noMute = DeviceVolume(deviceUID: "d", deviceName: "D", volume: 0.5, muted: nil)
        #expect(VolumeKey.mute.change(for: noMute, fine: false) == nil)
        #expect(VolumeKey.down.change(for: noMute, fine: false) == .init(volume: 7.0 / 16, muted: nil))
    }

    @MainActor
    @Test func pressSetsTheVolumeBeforeUnmuting() throws {
        let fake = FakeDeviceVolume(current: DeviceVolume(deviceUID: "d", deviceName: "D", volume: 0.5, muted: true))
        #expect(try fake.press(.up) == .init(volume: 9.0 / 16, muted: false))
        #expect(fake.log == ["volume \(9.0 / 16)", "unmute"])

        fake.current = nil  // not connected
        #expect(try fake.press(.up) == nil)
        #expect(fake.log.count == 2)
    }
}
