import AudioToolbox
import CoreAudio

/// An output device's own volume and mute: what the macOS volume slider, the volume keys and Control Center change
/// for the default output. Separate from the per-rule volumes, which scale an app's audio *before* it reaches the
/// device; both apply.
struct DeviceVolume: Equatable, Sendable {
    let deviceUID: String
    let deviceName: String
    /// 0…1, the same value the system slider shows. nil if the device has no volume control (often HDMI or
    /// DisplayPort: the TV or monitor sets the level).
    var volume: Double?
    /// nil if the device can't mute.
    var muted: Bool?

    /// The same reading under another name (the user's, see `AppModel.named`).
    func named(_ name: String) -> DeviceVolume {
        DeviceVolume(deviceUID: deviceUID, deviceName: name, volume: volume, muted: muted)
    }
}

/// Which device a `DeviceVolumeControl` follows.
enum DeviceVolumeTarget: Hashable, Sendable {
    /// Whatever is selected in System Settings ▸ Sound, following every change (the System Volume row).
    case systemDefault
    /// One device, by UID, whether or not it's connected right now (the active audio device, phase 10).
    case device(uid: String)
}

/// Reads and sets one device's volume. A protocol so tests use a fake: a test must never change the real volume.
///
/// `current` must be observable (`@Observable`): the event stream (`GET /v1/events`) finds out about volume changes,
/// including the volume keys, by observing it.
@MainActor
protocol DeviceVolumeControl: AnyObject {
    /// Which device to follow; nil = none (`current` is then nil too).
    var target: DeviceVolumeTarget? { get set }
    /// The target's volume right now; nil if there's no target, or it isn't connected.
    var current: DeviceVolume? { get }
    func setVolume(_ volume: Double) throws(DeviceVolumeError)
    func setMuted(_ muted: Bool) throws(DeviceVolumeError)
}

enum DeviceVolumeError: Error, Equatable, CustomStringConvertible {
    /// No device to set: no default output, or the target device isn't connected.
    case noDevice(String)
    /// The device has no such control, or doesn't let it be set.
    case unsupported(String)
    case failed(String)

    var description: String {
        switch self {
        case .noDevice(let message), .unsupported(let message), .failed(let message): message
        }
    }
}

/// The real thing, on the HAL. Keeps `current` up to date with listeners, so the volume keys, Control Center and other
/// apps changing the volume all show up (and reach the event stream) within milliseconds:
///
/// - on the system object: `kAudioHardwarePropertyDefaultOutputDevice` (a new default is a different device for the
///   `.systemDefault` target) and `kAudioHardwarePropertyDevices` (a `.device` target was plugged in or out). On
///   either, the device is resolved again and the two listeners below move to it.
/// - on the resolved device: its volume and mute, output scope.
///
/// - Volume: `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` ('vmvc'). One 0…1 value for the whole device,
///   whatever controls it actually has: a main volume control, or one per channel (it moves those together and keeps
///   their balance). The header says it's only for the old Audio Hardware Service functions, but those were retired
///   in macOS 10.11 and the HAL answers it directly (checked by a probe before writing this).
/// - Mute: `kAudioDevicePropertyMute`, a CoreAudio boolean (`UInt32`).
///
/// Both in `scope`: output (the speaker side) by default, or input for a microphone's gain and mute (phase 12). The
/// same two properties answer in input scope (spike 12.1: the built-in mic and the EarPods). A headset has both, one
/// watcher each. In input scope, `.systemDefault` means the default *input*.
@Observable
final class CoreAudioDeviceVolume: DeviceVolumeControl {
    var target: DeviceVolumeTarget? {
        didSet { if target != oldValue { refresh() } }
    }
    private(set) var current: DeviceVolume?

    @ObservationIgnored private let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    @ObservationIgnored private let muteSelector = kAudioDevicePropertyMute
    /// Output (speaker side) or input (microphone side). Fixed for the watcher's life.
    @ObservationIgnored let scope: AudioScope
    /// The default-device and device-list listeners on the system object.
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    /// The volume and mute listeners on the resolved device.
    @ObservationIgnored private var deviceListeners: [PropertyListener] = []
    @ObservationIgnored private var listenedDevice: AudioObjectID = .unknown

    init(target: DeviceVolumeTarget?, scope: AudioScope = .output) {
        self.target = target  // `didSet` doesn't run during init: refresh() below does its work
        self.scope = scope
        let defaultSelector = scope == .input ? kAudioHardwarePropertyDefaultInputDevice
                                              : kAudioHardwarePropertyDefaultOutputDevice
        systemListeners = [defaultSelector, kAudioHardwarePropertyDevices].compactMap { selector in
            try? PropertyListener(objectID: .system, selector: selector, queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    func setVolume(_ volume: Double) throws(DeviceVolumeError) {
        let device = try settableDevice(volumeSelector, what: "volume control")
        do {
            try device.write(volumeSelector, scope: scope, value: Float32(min(max(volume, 0), 1)))
        } catch {
            throw .failed("Couldn't set the volume: \(error)")
        }
        refresh()  // so a PUT answers with the new value, without waiting for the listener
    }

    func setMuted(_ muted: Bool) throws(DeviceVolumeError) {
        let device = try settableDevice(muteSelector, what: "mute")
        do {
            try device.write(muteSelector, scope: scope, value: UInt32(muted ? 1 : 0))
        } catch {
            throw .failed("Couldn't \(muted ? "mute" : "unmute"): \(error)")
        }
        refresh()
    }

    /// The target's runtime ID right now, or `.unknown`. Resolved again every time: a device gets a new ID when it
    /// reconnects (the UID stays).
    private func resolveDevice() -> AudioObjectID {
        switch target {
        case nil: .unknown
        case .systemDefault:
            (try? scope == .input ? AudioObjectID.readDefaultInputDevice() : AudioObjectID.readDefaultOutputDevice())
                ?? .unknown
        case .device(let uid): (try? AudioObjectID.deviceID(forUID: uid)) ?? .unknown
        }
    }

    /// Re-reads the target's volume and mute, moving the listeners if it now resolves to another device. Assigns only
    /// on a real change: every assignment to an observed property notifies, and each would cost an event.
    private func refresh() {
        let device = resolveDevice()
        if device != listenedDevice { listen(to: device) }

        var new: DeviceVolume?
        if device.isValid, let uid = try? device.readDeviceUID() {
            let volume = device.has(volumeSelector, scope: scope)
                ? (try? device.read(volumeSelector, scope: scope, as: Float32.self)).map(Double.init) : nil
            let muted = device.has(muteSelector, scope: scope)
                ? try? device.readBool(muteSelector, scope: scope) : nil
            new = DeviceVolume(deviceUID: uid, deviceName: (try? device.readName()) ?? uid, volume: volume, muted: muted)
        }
        if new != current { current = new }
    }

    private func listen(to device: AudioObjectID) {
        deviceListeners.forEach { $0.cancel() }
        listenedDevice = device
        guard device.isValid else { deviceListeners = []; return }
        // A device without one of the controls simply gets no listener for it (adding one fails).
        deviceListeners = [volumeSelector, muteSelector].compactMap { selector in
            try? PropertyListener(objectID: device, selector: selector, scope: scope, queue: .main) { [weak self] in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    /// The target, if it's connected, has the control and lets it be set.
    private func settableDevice(_ selector: AudioObjectPropertySelector, what: String) throws(DeviceVolumeError) -> AudioObjectID {
        let device = resolveDevice()
        guard device.isValid else {
            let direction = scope == .input ? "input" : "output"
            throw .noDevice(target == .systemDefault ? "There's no default \(direction) device" : "The device isn't connected")
        }
        guard device.has(selector, scope: scope), device.isSettable(selector, scope: scope) else {
            let name = (try? device.readName()) ?? "The device"
            throw .unsupported("\(name) has no \(what) Arlowe Audio Router can set")
        }
        return device
    }
}
