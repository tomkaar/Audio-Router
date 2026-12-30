import Foundation

/// Which apps are audio clients right now, which of them are playing, and which helper processes belong to each. It
/// updates by itself.
///
/// Two consumers:
///   - **"Playing Now"** (the panel, the API): `playingApps`.
///   - **The Router**: per app, `ownedHelperBundleIDs` to learn into the rule's bundle tap, and
///     `sharedHelperObjectIDs` for the object tap (Safari's WebKit GPU process).
///
/// A protocol, like `DeviceMonitor`: the app runs on `CoreAudioProcessMonitor`, tests on a fake that starts and stops
/// apps. Every property must be observable (`@Observable`), for the same reason as there.
@MainActor
public protocol ProcessMonitor: AnyObject {
    /// Every app that has at least one audio process, sorted by name. Never Arlowe Audio Router itself.
    var apps: [AudioApp] { get }
    /// Set when the processes couldn't be read, or changes to them can't be followed.
    var lastError: String? { get }

    /// Reads the current state and starts following it. Safe to call again.
    func start()
    func stop()
}

extension ProcessMonitor {
    public var playingApps: [AudioApp] { apps.filter(\.isPlaying) }

    /// The app with this bundle ID, if it currently has audio processes. Case-insensitive, like bundle IDs.
    public func app(withBundleID bundleID: String) -> AudioApp? {
        apps.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
    }
}
