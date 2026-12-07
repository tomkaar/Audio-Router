import SwiftUI

/// Entry point. AudioRouter is a menu-bar-only agent (`LSUIElement` in Config/Info.plist), so its only scene is a
/// `MenuBarExtra`. There is no window and no Dock icon. The real UI is the Raycast extension; this menu only shows status.
@main
struct AudioRouterApp: App {
    @State private var model: AppModel
    @State private var shutdown: Shutdown

    init() {
        Log.app.info("AudioRouter \(Self.version, privacy: .public) starting (tests: \(AppEnvironment.isRunningTests))")
        let model = AppModel()
        _model = State(initialValue: model)
        let shutdown = Shutdown(handleSignals: !AppEnvironment.isRunningTests)
        _shutdown = State(initialValue: shutdown)

        // Under unit tests the test bundle runs inside this app. It must not route anything (it would tap real apps
        // alongside a running AudioRouter) or pop up the permission prompt; tests build their own AppModel instead.
        guard !AppEnvironment.isRunningTests else { return }

        // Before any route exists: afterwards the sweep would destroy our own live aggregates.
        OrphanCleanup.destroyLeftoverAggregates()
        model.start()
        shutdown.onTerminate { model.stop() }
    }

    var body: some Scene {
        MenuBarExtra("AudioRouter", systemImage: "hifispeaker.2") {
            StatusMenu(model: model)
        }
    }

    /// Marketing version from the bundle (MARKETING_VERSION build setting).
    /// `nonisolated`: `App` is @MainActor, so members would otherwise be main-actor-only. Bundle reads are thread-safe.
    nonisolated static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
