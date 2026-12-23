import AppKit
import Foundation

/// The panel's browser sections (13.4): what they show, and their buttons. Commands go to the tab over its browser's
/// connection (`BrowserSessions.send`); the tab's next session shows the result.
extension AppModel {
    /// One group per browser app with tabs, for the panel's sections.
    var browserGroups: [BrowserPanel.Group] {
        BrowserPanel.groups(from: browsers.connected)
    }

    /// ⏮ ⏯ ⏭ on a tab's player.
    func sendToTab(_ command: MediaCommand, _ tab: BrowserPanel.Tab) {
        send(BrowserCommand(command), to: tab)
    }

    /// The tab's progress bar, clicked or dragged.
    func seekTab(_ tab: BrowserPanel.Tab, to position: TimeInterval) {
        send(.seek(position), to: tab)
    }

    /// Clicking a tab's cover or title: the browser comes to the front with that tab selected. The extension selects
    /// the tab and focuses its window; activating the app here makes sure the browser comes forward even if Chrome
    /// doesn't raise itself for a background extension.
    func focusTab(_ tab: BrowserPanel.Tab) {
        send(.focus, to: tab)
        if let bundleID = tab.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func send(_ command: BrowserCommand, to tab: BrowserPanel.Tab) {
        do {
            try browsers.send(command, tabID: tab.session.tabID, to: tab.browserID)
        } catch {
            // The browser or tab went away between showing the row and the click: its row goes with the next update.
            Log.browser.info("Command for a tab that's gone: \(String(describing: error), privacy: .public)")
        }
    }
}
