/// Whether Arlowe Audio Router may record system audio, which routing needs.
public enum AudioCapturePermissionStatus: String, Sendable {
    case granted
    case denied
    /// Never asked. The only state in which asking actually shows a prompt.
    case notDetermined
    /// The private API isn't available, or returned something we don't recognise.
    case unknown
}

/// The "System Audio Recording" permission: its status, and asking for it.
///
/// A protocol, like `DeviceMonitor`: the real one asks macOS, which only the app can do. `status` must be observable
/// (`@Observable`): the router reconciles when it changes. macOS doesn't say when that happens, so `refresh()` is called
/// every few seconds. It must assign only on a real change, or each of those calls would cause a reconcile.
@MainActor
public protocol AudioCapturePermissionChecking: AnyObject {
    var status: AudioCapturePermissionStatus { get }
    /// What macOS answered, as it came, for checking by hand (the ⋯ menu).
    var details: String { get }

    /// Reads the status again, without asking the user.
    func refresh()
    /// Shows the system prompt if the user was never asked. Does nothing otherwise.
    func requestIfNeeded()
}
