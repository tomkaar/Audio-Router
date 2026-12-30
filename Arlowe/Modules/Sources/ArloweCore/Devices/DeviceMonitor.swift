/// The audio devices as macOS has them: which are connected, which are the defaults, and choosing a default. It
/// updates by itself, whoever makes the change.
///
/// A protocol, like `DeviceVolumeControl`: the app runs on `CoreAudioDeviceMonitor`, tests on a fake that can plug
/// devices in and out and never changes the real defaults. It only reports what's there. The names the user gave
/// devices are added on top by `AudioDevices`, which is what the rest of the app reads.
///
/// Every property must be observable (`@Observable`): routing, the panel and the event stream (`GET /v1/events`) find
/// out about changes by observing them.
@MainActor
public protocol DeviceMonitor: AnyObject {
    /// The connected output devices, with macOS's names.
    var outputs: [AudioDevice] { get }
    /// The connected input devices, with macOS's names. A device with a mic and a speaker (EarPods) is in both lists,
    /// under one UID.
    var inputs: [AudioDevice] { get }
    var defaultOutputUID: String? { get }
    var defaultInputUID: String? { get }
    /// Set when the devices couldn't be read, or changes to them can't be followed.
    var lastError: String? { get }

    /// Reads the current state and starts following it. Safe to call again.
    func start()
    func stop()

    /// Makes a device from `outputs` the default output. `defaultOutputUID` follows before this returns.
    func setDefaultOutput(_ device: AudioDevice) throws(DefaultOutputError)
    /// Makes a device from `inputs` the default input. `defaultInputUID` follows before this returns.
    func setDefaultInput(_ device: AudioDevice) throws(DefaultInputError)
}

/// Why the default output couldn't be set.
public enum DefaultOutputError: Error, Equatable, CustomStringConvertible {
    case notConnected(String)
    case failed(String)

    public var description: String {
        switch self {
        case .notConnected(let uid): "No connected output device with UID \(uid)"
        case .failed(let message): message
        }
    }
}

/// Why the default input couldn't be set.
public enum DefaultInputError: Error, Equatable, CustomStringConvertible {
    case notConnected(String)
    case failed(String)

    public var description: String {
        switch self {
        case .notConnected(let uid): "No connected input device with UID \(uid)"
        case .failed(let message): message
        }
    }
}
