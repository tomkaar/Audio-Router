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
///
/// `current` must be observable (`@Observable`): the event stream (`GET /v1/events`) finds out about volume changes,
/// including the volume keys, by observing it.
@MainActor
protocol SystemVolumeControl: AnyObject {
    /// The default output's volume right now; nil if there's no default output.
    var current: SystemVolume? { get }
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

/// The real thing, on the HAL. Keeps `current` up to date with listeners, so the volume keys, Control Center and other
/// apps changing the volume all show up (and reach the event stream) within milliseconds:
///
/// - on the system object: `kAudioHardwarePropertyDefaultOutputDevice`. A new default means a different device, so
///   the two listeners below move to it.
/// - on the default output: its volume and mute, output scope.
///
/// - Volume: `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` ('vmvc'). One 0…1 value for the whole device,
///   whatever controls it actually has: a main volume control, or one per channel (it moves those together and keeps
///   their balance). The header says it's only for the old Audio Hardware Service functions, but those were retired
///   in macOS 10.11 and the HAL answers it directly (checked by a probe before writing this).
/// - Mute: `kAudioDevicePropertyMute`, a CoreAudio boolean (`UInt32`).
/// Both in output scope: a headset has an input (mic) volume and mute too.
@Observable
final class CoreAudioSystemVolume: SystemVolumeControl {
    private(set) var current: SystemVolume?

    @ObservationIgnored private let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    @ObservationIgnored private let muteSelector = kAudioDevicePropertyMute
    @ObservationIgnored private var defaultListener: PropertyListener?
    /// The volume and mute listeners on the current default output.
    @ObservationIgnored private var deviceListeners: [PropertyListener] = []
    @ObservationIgnored private var listenedDevice: AudioObjectID = .unknown

    init() {
        defaultListener = try? PropertyListener(objectID: .system, selector: kAudioHardwarePropertyDefaultOutputDevice,
                                                queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func setVolume(_ volume: Double) throws(SystemVolumeError) {
        let device = try settableDevice(volumeSelector, what: "volume control")
        do {
            try device.write(volumeSelector, scope: .output, value: Float32(min(max(volume, 0), 1)))
        } catch {
            throw .failed("Couldn't set the volume: \(error)")
        }
        refresh()  // so a PUT answers with the new value, without waiting for the listener
    }

    func setMuted(_ muted: Bool) throws(SystemVolumeError) {
        let device = try settableDevice(muteSelector, what: "mute")
        do {
            try device.write(muteSelector, scope: .output, value: UInt32(muted ? 1 : 0))
        } catch {
            throw .failed("Couldn't \(muted ? "mute" : "unmute"): \(error)")
        }
        refresh()
    }

    /// Re-reads the default output's volume and mute, moving the listeners if the default changed. Assigns only on a
    /// real change: every assignment to an observed property notifies, and each would cost an event.
    private func refresh() {
        let device = (try? AudioObjectID.readDefaultOutputDevice()) ?? .unknown
        if device != listenedDevice { listen(to: device) }

        var new: SystemVolume?
        if device.isValid, let uid = try? device.readDeviceUID() {
            let volume = device.has(volumeSelector, scope: .output)
                ? (try? device.read(volumeSelector, scope: .output, as: Float32.self)).map(Double.init) : nil
            let muted = device.has(muteSelector, scope: .output)
                ? try? device.readBool(muteSelector, scope: .output) : nil
            new = SystemVolume(deviceUID: uid, deviceName: (try? device.readName()) ?? uid, volume: volume, muted: muted)
        }
        if new != current { current = new }
    }

    private func listen(to device: AudioObjectID) {
        deviceListeners.forEach { $0.cancel() }
        listenedDevice = device
        guard device.isValid else { deviceListeners = []; return }
        // A device without one of the controls simply gets no listener for it (adding one fails).
        deviceListeners = [volumeSelector, muteSelector].compactMap { selector in
            try? PropertyListener(objectID: device, selector: selector, scope: .output, queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.refresh() }
            }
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
