import CoreAudio
import Testing
@testable import Arlowe
@testable import ArloweAudio
@testable import ArloweCore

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

    /// Input scope: `.systemDefault` is the default *input*, read the same way (gain and mute of the mic side).
    @Test func readsTheDefaultInputInInputScope() throws {
        guard let id = try? AudioObjectID.readDefaultInputDevice(), id.isValid else { return }  // no input at all
        let current = try #require(CoreAudioDeviceVolume(target: .systemDefault, scope: .input).current)
        #expect(current.deviceUID == (try id.readDeviceUID()))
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

    /// Levels the wired EarPods keep for what they're sent (measured): a few land just under or over the step.
    private static let earPods: [Double: Double] = [2.0 / 16: 0.1225, 8.0 / 16: 0.501736, 3.0 / 16: 0.187778]

    /// The EarPods keep 0.1225 for 2/16: the next press up must not send 2/16 again (and get 0.1225 again, forever).
    @MainActor
    @Test func pressUpGetsPastALevelTheDeviceRoundsDown() throws {
        let fake = FakeDeviceVolume(current: DeviceVolume(deviceUID: "d", deviceName: "EarPods", volume: 1.0 / 16, muted: false))
        fake.rounding = { Self.earPods[$0] ?? $0 }

        try fake.press(.up)
        #expect(fake.current?.volume == 0.1225)
        #expect(try fake.press(.up) == .init(volume: 3.0 / 16, muted: nil))
        #expect(fake.current?.volume == 0.187778)
        #expect(fake.log == ["volume \(2.0 / 16)", "volume \(2.0 / 16)", "volume \(3.0 / 16)"])
    }

    /// The other way round: they keep 0.5017 for 8/16, so a press down from there must not land on 0.5017 again.
    @MainActor
    @Test func pressDownGetsPastALevelTheDeviceRoundsUp() throws {
        let fake = FakeDeviceVolume(current: DeviceVolume(deviceUID: "d", deviceName: "EarPods", volume: 0.501736, muted: false))
        fake.rounding = { Self.earPods[$0] ?? $0 }

        #expect(try fake.press(.down) == .init(volume: 7.0 / 16, muted: nil))
        #expect(fake.log == ["volume \(8.0 / 16)", "volume \(7.0 / 16)"])
    }

    /// A device that can't go any further (stuck at its top level) ends the search at the end of the scale.
    @MainActor
    @Test func pressStopsAtTheEndOfTheScale() throws {
        let fake = FakeDeviceVolume(current: DeviceVolume(deviceUID: "d", deviceName: "D", volume: 14.0 / 16, muted: false))
        fake.rounding = { _ in 14.0 / 16 }

        #expect(try fake.press(.up) == .init(volume: 1, muted: nil))
        #expect(fake.log == ["volume \(15.0 / 16)", "volume 1.0"])
        fake.current?.volume = 1
        #expect(try fake.press(.up) == .init(volume: 1, muted: nil))
        #expect(fake.log.count == 3)
    }
}
