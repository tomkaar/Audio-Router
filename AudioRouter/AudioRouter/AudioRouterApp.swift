import SwiftUI

/// Entry point. AudioRouter is a menu-bar-only agent (`LSUIElement` in Config/Info.plist), so its only scene is a
/// `MenuBarExtra`. There is no window and no Dock icon. The real UI is the Raycast extension; this menu only shows status.
@main
struct AudioRouterApp: App {
    var body: some Scene {
        MenuBarExtra("AudioRouter", systemImage: "hifispeaker.2") {
            Text("AudioRouter \(Self.version)")

            Divider()

            Button("Quit AudioRouter") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    /// Marketing version from the bundle (MARKETING_VERSION build setting).
    /// `nonisolated`: `App` is @MainActor, so members would otherwise be main-actor-only. Bundle reads are thread-safe.
    nonisolated static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
