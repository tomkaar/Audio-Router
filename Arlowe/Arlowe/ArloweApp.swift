import SwiftUI

/// Entry point. Arlowe Audio Router is a menu-bar-only agent (`LSUIElement` in Config/Info.plist), so its only scene is a
/// `MenuBarExtra` (a Control Center–style panel). No Dock icon. The main UI is the Raycast extension; the panel shows
/// status and levels. Started by `Main` (Main.swift), unless a browser started this binary as its extension's host.
struct ArloweApp: App {
    @State private var model: AppModel
    @State private var shutdown: Shutdown

    init() {
        Log.app.info("Arlowe Audio Router \(Self.version, privacy: .public) starting (tests: \(AppEnvironment.isRunningTests))")
        let model = AppModel()
        _model = State(initialValue: model)
        let shutdown = Shutdown(handleSignals: !AppEnvironment.isRunningTests)
        _shutdown = State(initialValue: shutdown)

        // Under unit tests the test bundle runs inside this app. It must not route anything (it would tap real apps
        // alongside a running Arlowe Audio Router) or pop up the permission prompt; tests build their own AppModel instead.
        guard !AppEnvironment.isRunningTests else { return }

        // Before any route exists: afterwards the sweep would destroy our own live aggregates.
        OrphanCleanup.destroyLeftoverAggregates()
        model.start()
        model.updates.start()  // here, not in model.start(): tests start models too, and must never ask GitHub
        BrowserHostManifest.installAll()  // tells Chrome where the extension's host is (this binary); see NativeHost
        shutdown.onTerminate { model.stop() }
    }

    var body: some Scene {
        // The label is a view, so it redraws by itself whenever what `arloweMood` reads changes (AppModel is
        // @Observable). It's an `NSImage` because the menu bar ignores SwiftUI sizing; see `ArloweMood.menuBarImage`.
        MenuBarExtra {
            StatusMenu(model: model)
        } label: {
            Image(nsImage: model.arloweMood.menuBarImage)
                .accessibilityLabel(model.arloweMood.accessibilityLabel)
        }
        // A panel, not a menu: real views, so levels update live and can be dragged (see StatusMenu).
        .menuBarExtraStyle(.window)
    }

    /// Marketing version from the bundle (MARKETING_VERSION build setting).
    /// `nonisolated`: `App` is @MainActor, so members would otherwise be main-actor-only. Bundle reads are thread-safe.
    nonisolated static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
