import SwiftUI

/// Entry point. AudioRouter is a menu-bar-only agent (`LSUIElement` in Config/Info.plist), so its only scene is a
/// `MenuBarExtra`. There is no window and no Dock icon. The real UI is the Raycast extension; this menu only shows status.
@main
struct AudioRouterApp: App {
    @State private var permission: AudioCapturePermission
    @State private var deviceMonitor: DeviceMonitor
    @State private var processMonitor: ProcessMonitor
    @State private var shutdown: Shutdown
    #if DEBUG
    @State private var debugRoutes: DebugRoutes  // TEMPORARY: step 2.2 → 2.8
    #endif

    init() {
        Log.app.info("AudioRouter \(Self.version, privacy: .public) starting (tests: \(AppEnvironment.isRunningTests))")

        // Before any route exists: afterwards the sweep would destroy our own live aggregates.
        OrphanCleanup.destroyLeftoverAggregates()
        let shutdown = Shutdown(handleSignals: !AppEnvironment.isRunningTests)
        _shutdown = State(initialValue: shutdown)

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

        // Same for processes: reading the process list needs no permission (only tapping does).
        let processMonitor = ProcessMonitor()
        processMonitor.start()
        _processMonitor = State(initialValue: processMonitor)

        #if DEBUG
        let debugRoutes = DebugRoutes()
        _debugRoutes = State(initialValue: debugRoutes)
        shutdown.onTerminate { debugRoutes.stop() }
        #endif
    }

    var body: some Scene {
        MenuBarExtra("AudioRouter", systemImage: "hifispeaker.2") {
            #if DEBUG
            StatusMenu(permission: permission, deviceMonitor: deviceMonitor, processMonitor: processMonitor,
                       debugRoutes: debugRoutes)
            #else
            StatusMenu(permission: permission, deviceMonitor: deviceMonitor, processMonitor: processMonitor)
            #endif
        }
    }

    /// Marketing version from the bundle (MARKETING_VERSION build setting).
    /// `nonisolated`: `App` is @MainActor, so members would otherwise be main-actor-only. Bundle reads are thread-safe.
    nonisolated static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
