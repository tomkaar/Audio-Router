/// An output device's own volume and mute: what the macOS volume slider, the volume keys and Control Center change
/// for the default output. Separate from the per-rule volumes, which scale an app's audio *before* it reaches the
/// device; both apply.
public struct DeviceVolume: Equatable, Sendable {
    public let deviceUID: String
    public let deviceName: String
    /// 0…1, the same value the system slider shows. nil if the device has no volume control (often HDMI or
    /// DisplayPort: the TV or monitor sets the level).
    public var volume: Double?
    /// nil if the device can't mute.
    public var muted: Bool?

    public init(deviceUID: String, deviceName: String, volume: Double? = nil, muted: Bool? = nil) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.volume = volume
        self.muted = muted
    }

    /// The same reading under another name (the user's, see `AppModel.named`).
    public func named(_ name: String) -> DeviceVolume {
        DeviceVolume(deviceUID: deviceUID, deviceName: name, volume: volume, muted: muted)
    }
}

/// Which device a `DeviceVolumeControl` follows.
public enum DeviceVolumeTarget: Hashable, Sendable {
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
public protocol DeviceVolumeControl: AnyObject {
    /// Which device to follow; nil = none (`current` is then nil too).
    var target: DeviceVolumeTarget? { get set }
    /// The target's volume right now; nil if there's no target, or it isn't connected.
    var current: DeviceVolume? { get }
    func setVolume(_ volume: Double) throws(DeviceVolumeError)
    func setMuted(_ muted: Bool) throws(DeviceVolumeError)
}

public enum DeviceVolumeError: Error, Equatable, CustomStringConvertible {
    /// No device to set: no default output, or the target device isn't connected.
    case noDevice(String)
    /// The device has no such control, or doesn't let it be set.
    case unsupported(String)
    case failed(String)

    public var description: String {
        switch self {
        case .noDevice(let message), .unsupported(let message), .failed(let message): message
        }
    }
}
