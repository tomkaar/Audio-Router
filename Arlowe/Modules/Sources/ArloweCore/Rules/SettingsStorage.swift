/// Everything Arlowe Audio Router remembers between launches, as one value: what `RulesStore` holds and a
/// `SettingsStorage` keeps. A fresh one is what the app starts with the first time.
public struct SavedState: Equatable, Sendable {
    /// Keyed by app bundle ID.
    public var rules: [String: Rule] = [:]
    public var activeAudioDevice: ActiveAudioDevice?
    public var hiddenDevices: [HiddenDevice] = []
    public var hiddenInputs: [HiddenDevice] = []
    public var deviceSettings: [DeviceSettings] = []
    public var settings = Settings()

    public init(rules: [String: Rule] = [:], activeAudioDevice: ActiveAudioDevice? = nil,
                hiddenDevices: [HiddenDevice] = [], hiddenInputs: [HiddenDevice] = [],
                deviceSettings: [DeviceSettings] = [], settings: Settings = Settings()) {
        self.rules = rules
        self.activeAudioDevice = activeAudioDevice
        self.hiddenDevices = hiddenDevices
        self.hiddenInputs = hiddenInputs
        self.deviceSettings = deviceSettings
        self.settings = settings
    }
}

/// Where the `RulesStore` keeps what it holds. A protocol, like `DeviceMonitor`: the app uses `SettingsFile`
/// (settings.json), tests can keep it in memory. So the store decides *what* changes, and knows nothing about files.
@MainActor
public protocol SettingsStorage {
    /// What was saved last. Nothing saved yet is not an error: that's a fresh `SavedState`.
    func load() throws(SettingsLoadError) -> SavedState
    /// Replaces what's saved with `state`, all of it or (when it throws) nothing.
    func save(_ state: SavedState) throws
}

/// Why what's saved couldn't be loaded, for people (the panel shows it).
public struct SettingsLoadError: Error, Equatable {
    public let message: String

    public init(message: String) {
        self.message = message
    }
}
