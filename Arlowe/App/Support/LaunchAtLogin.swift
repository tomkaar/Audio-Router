import ArloweCore
import Foundation
import Observation
import ServiceManagement

/// "Launch at Login" via `SMAppService.mainApp` (macOS 13+): registers *this app bundle* as a login item, listed in
/// System Settings ▸ General ▸ Login Items. No helper app, no LaunchAgent plist to write.
///
/// It registers whichever copy is running, so do it from the installed copy in /Applications (scripts/install.sh),
/// not from an Xcode build in DerivedData, which moves with every clean build. The menu says so when needed.
///
/// The status can change outside the app (the user removes the item in System Settings),
/// so it's re-read whenever the menu opens.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var lastError: String?

    private let service = SMAppService.mainApp

    init() {
        refresh()
    }

    /// On, or waiting for the user to approve it in System Settings (then it *will* launch at login once approved).
    var isEnabled: Bool { status == .enabled || status == .requiresApproval }

    func refresh() {
        let current = service.status
        if current != status { status = current }
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            lastError = nil
            Log.app.info("Launch at Login \(enabled ? "enabled" : "disabled") for \(Bundle.main.bundlePath, privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            Log.app.error("Launch at Login change failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    /// Opens System Settings ▸ General ▸ Login Items, where a `requiresApproval` item is switched on.
    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// One line for the menu, or nil when there's nothing to say. (`nonisolated`: pure, no need for the main actor.)
    nonisolated static func note(status: SMAppService.Status, bundlePath: String) -> String? {
        if status == .requiresApproval { return "Needs approval in System Settings ▸ Login Items" }
        if !isInstalled(bundlePath: bundlePath) { return "Running from a build folder: install with scripts/install.sh" }
        return nil
    }

    /// The installed copy lives directly in /Applications (or ~/Applications).
    nonisolated static func isInstalled(bundlePath: String) -> Bool {
        let folder = (bundlePath as NSString).deletingLastPathComponent
        return folder == "/Applications" || folder == (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
    }
}
