import ArloweAudio
import ArloweCore
import SwiftUI

/// Entry point. Arlowe Audio Router is a menu-bar-only agent (`LSUIElement` in Config/Info.plist), so its only scene is a
/// `MenuBarExtra` (a Control Center–style panel). No Dock icon. The main UI is the Raycast extension; the panel shows
/// status and levels. Started by `Main` (Main.swift).
///
/// The one place that knows every part: it creates the shared model, then gives it to the two ways in, the panel (Panel/)
/// and the socket API (Server/). Both know the model; the model knows neither of them, and they don't know each other.
struct ArloweApp: App {
    @State private var panel: PanelModel
    @State private var api: APIServer
    @State private var shutdown: Shutdown
    /// For the panel's "Show settings.json".
    private let settingsFile: URL

    init() {
        Log.app.info("Arlowe Audio Router \(AppEnvironment.version, privacy: .public) starting (tests: \(AppEnvironment.isRunningTests))")
        let settings = SettingsFile()
        settingsFile = settings.url
        let model = AppModel.live(store: RulesStore(storage: settings))
        let panel = PanelModel(app: model)
        _panel = State(initialValue: panel)
        let api = APIServer(model: model) { panel.apiState = $0 }
        _api = State(initialValue: api)
        let shutdown = Shutdown(handleSignals: !AppEnvironment.isRunningTests)
        _shutdown = State(initialValue: shutdown)

        // Under unit tests the test bundle runs inside this app. It must not route anything (it would tap real apps
        // alongside a running Arlowe Audio Router) or pop up the permission prompt; tests build their own AppModel instead.
        guard !AppEnvironment.isRunningTests else { return }

        // Before any route exists: afterwards the sweep would destroy our own live aggregates.
        OrphanCleanup.destroyLeftoverAggregates()
        model.start()
        api.start()  // after the model: by the time Raycast can ask, the state it gets back is already reconciled
        panel.updates.start()  // only here: tests make panel models too, and must never ask GitHub
        shutdown.onTerminate { model.stop() }  // first: it gives the volume keys back to macOS
        shutdown.onTerminate { panel.stop() }
        shutdown.onTerminate { api.stop() }
    }

    var body: some Scene {
        // The label is a view, so it redraws by itself whenever what `arloweMood` reads changes (both models are
        // @Observable). It's an `NSImage` because the menu bar ignores SwiftUI sizing; see `ArloweMood.menuBarImage`.
        MenuBarExtra {
            StatusMenu(panel: panel, settingsFile: settingsFile)
        } label: {
            Image(nsImage: panel.arloweMood.menuBarImage)
                .accessibilityLabel(panel.arloweMood.accessibilityLabel)
        }
        // A panel, not a menu: real views, so levels update live and can be dragged (see StatusMenu).
        .menuBarExtraStyle(.window)
    }
}
