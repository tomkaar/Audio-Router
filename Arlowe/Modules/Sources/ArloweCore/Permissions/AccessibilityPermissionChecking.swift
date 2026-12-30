/// The Accessibility permission, which taking the volume keys from macOS needs.
///
/// A protocol for the same reason as `AudioCapturePermissionChecking`, with the same demands: `isTrusted` must be
/// observable (the key tap starts and stops with it), and `refresh()` assigns only on a real change.
@MainActor
public protocol AccessibilityPermissionChecking: AnyObject {
    var isTrusted: Bool { get }

    /// Reads the status again, without asking the user.
    func refresh()
    /// Shows the system dialog if not granted. Does nothing otherwise.
    func requestIfNeeded()
}
