/// Everything Arlowe Audio Router remembers between launches, as one value: what `RulesStore` holds and a
/// `SettingsStorage` keeps. A fresh one is what the app starts with the first time.
struct SavedState: Equatable, Sendable {
    /// Keyed by app bundle ID.
    var rules: [String: Rule] = [:]
    var activeAudioDevice: ActiveAudioDevice?
    var hiddenDevices: [HiddenDevice] = []
    var hiddenInputs: [HiddenDevice] = []
    var deviceSettings: [DeviceSettings] = []
    var settings = Settings()
}

/// Where the `RulesStore` keeps what it holds. A protocol, like `DeviceMonitor`: the app uses `SettingsFile`
/// (settings.json), tests can keep it in memory. So the store decides *what* changes, and knows nothing about files.
@MainActor
protocol SettingsStorage {
    /// What was saved last. Nothing saved yet is not an error: that's a fresh `SavedState`.
    func load() throws(SettingsLoadError) -> SavedState
    /// Replaces what's saved with `state`, all of it or (when it throws) nothing.
    func save(_ state: SavedState) throws
}

/// Why what's saved couldn't be loaded, for people (the panel shows it).
struct SettingsLoadError: Error, Equatable {
    let message: String
}
