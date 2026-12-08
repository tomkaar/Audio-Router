import AudioToolbox
import CoreAudio

/// The default output device's own volume and mute: what the macOS volume slider, the volume keys and Control Center
/// change. Separate from the per-rule volumes, which scale an app's audio *before* it reaches the device; both apply.
struct SystemVolume: Equatable, Sendable {
    let deviceUID: String
    let deviceName: String
    /// 0…1, the same value the system slider shows. nil if the device has no volume control (often HDMI or
    /// DisplayPort: the TV or monitor sets the level).
    var volume: Double?
    /// nil if the device can't mute.
    var muted: Bool?
}

/// Reads and sets the system volume. A protocol so tests use a fake: a test must never change the real volume.
@MainActor
protocol SystemVolumeControl: AnyObject {
    /// The default output's volume right now; nil if there's no default output.
    func read() -> SystemVolume?
    func setVolume(_ volume: Double) throws(SystemVolumeError)
    func setMuted(_ muted: Bool) throws(SystemVolumeError)
}

enum SystemVolumeError: Error, Equatable, CustomStringConvertible {
    case noDefaultOutput
    /// The device has no such control, or doesn't let it be set.
    case unsupported(String)
    case failed(String)

    var description: String {
        switch self {
        case .noDefaultOutput: "There's no default output device"
        case .unsupported(let message), .failed(let message): message
        }
    }
}

/// The real thing, straight on the HAL. No caching and no listener: it reads the current value when asked, which is
/// once per `GET /v1/state` (a few property reads, well under a millisecond).
///
/// - Volume: `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` ('vmvc'). One 0…1 value for the whole device,
///   whatever controls it actually has: a main volume control, or one per channel (it moves those together and keeps
///   their balance). The header says it's only for the old Audio Hardware Service functions, but those were retired
///   in macOS 10.11 and the HAL answers it directly (checked by a probe before writing this).
/// - Mute: `kAudioDevicePropertyMute`, a CoreAudio boolean (`UInt32`).
/// Both in output scope: a headset has an input (mic) volume and mute too.
final class CoreAudioSystemVolume: SystemVolumeControl {
    private let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    private let muteSelector = kAudioDevicePropertyMute

    func read() -> SystemVolume? {
        guard let device = try? AudioObjectID.readDefaultOutputDevice(), device.isValid,
              let uid = try? device.readDeviceUID() else { return nil }
        let volume = device.has(volumeSelector, scope: .output)
            ? (try? device.read(volumeSelector, scope: .output, as: Float32.self)).map(Double.init) : nil
        let muted = device.has(muteSelector, scope: .output)
            ? try? device.readBool(muteSelector, scope: .output) : nil
        return SystemVolume(deviceUID: uid, deviceName: (try? device.readName()) ?? uid, volume: volume, muted: muted)
    }

    func setVolume(_ volume: Double) throws(SystemVolumeError) {
        let device = try settableDevice(volumeSelector, what: "volume control")
        do {
            try device.write(volumeSelector, scope: .output, value: Float32(min(max(volume, 0), 1)))
        } catch {
            throw .failed("Couldn't set the volume: \(error)")
        }
    }

    func setMuted(_ muted: Bool) throws(SystemVolumeError) {
        let device = try settableDevice(muteSelector, what: "mute")
        do {
            try device.write(muteSelector, scope: .output, value: UInt32(muted ? 1 : 0))
        } catch {
            throw .failed("Couldn't \(muted ? "mute" : "unmute"): \(error)")
        }
    }

    /// The default output, if it has the control and lets it be set.
    private func settableDevice(_ selector: AudioObjectPropertySelector, what: String) throws(SystemVolumeError) -> AudioObjectID {
        guard let device = try? AudioObjectID.readDefaultOutputDevice(), device.isValid else { throw .noDefaultOutput }
        guard device.has(selector, scope: .output), device.isSettable(selector, scope: .output) else {
            let name = (try? device.readName()) ?? "The default output"
            throw .unsupported("\(name) has no \(what) AudioRouter can set")
        }
        return device
    }
}
