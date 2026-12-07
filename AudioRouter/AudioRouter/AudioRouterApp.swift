import SwiftUI

/// Entry point. AudioRouter is a menu-bar-only agent (`LSUIElement` in Config/Info.plist), so its only scene is a
/// `MenuBarExtra`. There is no window and no Dock icon. The real UI is the Raycast extension; this menu only shows status.
@main
struct AudioRouterApp: App {
    @State private var permission: AudioCapturePermission
    @State private var deviceMonitor: DeviceMonitor
    #if DEBUG
    @State private var debugRoutes = DebugRoutes()  // TEMPORARY: step 2.2 → 2.8
    #endif

    init() {
        Log.app.info("AudioRouter \(Self.version, privacy: .public) starting (tests: \(AppEnvironment.isRunningTests))")
        let permission = AudioCapturePermission()
        // Ask at launch, so the prompt appears right away instead of at the first route.
        // Skipped under unit tests: the test bundle runs inside this app and must not pop up dialogs.
        if !AppEnvironment.isRunningTests {
            permission.requestIfNeeded()
        }
        _permission = State(initialValue: permission)

        // Reading devices never prompts, so this also runs under tests (harmless, and it exercises the listeners).
        let deviceMonitor = DeviceMonitor()
        deviceMonitor.start()
        _deviceMonitor = State(initialValue: deviceMonitor)
    }

    var body: some Scene {
        MenuBarExtra("AudioRouter", systemImage: "hifispeaker.2") {
            #if DEBUG
            StatusMenu(permission: permission, deviceMonitor: deviceMonitor, debugRoutes: debugRoutes)
            #else
            StatusMenu(permission: permission, deviceMonitor: deviceMonitor)
            #endif
        }
    }

    /// Marketing version from the bundle (MARKETING_VERSION build setting).
    /// `nonisolated`: `App` is @MainActor, so members would otherwise be main-actor-only. Bundle reads are thread-safe.
    nonisolated static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
