import ArloweCore
import Foundation

/// The real `SettingsStorage`: `~/Library/Application Support/Arlowe/settings.json`.
///
/// File format (pretty-printed, sorted keys, so it's pleasant to read and edit by hand):
/// ```json
/// {
///   "rules" : [
///     { "appName" : "Music", "bundleID" : "com.apple.Music", "deviceUID" : "AppleUSBAudioEngine:…", "helperBundleIDs" : [ ], "volume" : 1 },
///     { "appName" : "Safari", "bundleID" : "com.apple.Safari", "followsSystemDefault" : true, "helperBundleIDs" : [ ], "volume" : 0.4 }
///   ],
///   "activeAudioDevice" : { "deviceName" : "EarPods", "deviceUID" : "AppleUSBAudioEngine:…" },
///   "hiddenDevices" : [ { "deviceName" : "LG ULTRAGEAR", "deviceUID" : "1E6DD35B-…_0C80D020" } ],
///   "hiddenInputs" : [ { "deviceName" : "ZoomAudioDevice", "deviceUID" : "zoom.us.zoomaudiodevice.001" } ],
///   "deviceSettings" : [ { "deviceName" : "EarPods", "deviceUID" : "AppleUSBAudioEngine:…", "icon" : "earbuds", "name" : "Desk" } ],
///   "settings" : { "showVolumeHUD" : true, "volumeHUDPosition" : "topRight" },
///   "version" : 1
/// }
/// ```
///
/// `activeAudioDevice` (phase 10), `hiddenDevices`, `hiddenInputs` and `deviceSettings` are optional and left out when
/// not set (or empty), so files from before them load unchanged and the version stays 1. `settings` is always written
/// (so it can be found and edited by hand), and a missing one loads as the defaults.
///
/// Guarantees:
/// - **Atomic writes**: `.atomic` writes to a temporary file and renames it over the old one, so a crash mid-write
///   leaves either the old or the new file, never half of one.
/// - **Tolerant load**: a missing file means nothing saved yet. A file that can't be decoded is moved aside to
///   `settings.corrupt.json`, so the next save can't destroy it.
struct SettingsFile: SettingsStorage {
    let url: URL

    nonisolated static let currentVersion = 1

    /// `~/Library/Application Support/Arlowe/settings.json`.
    static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Arlowe", directoryHint: .isDirectory)
            .appending(path: "settings.json")
    }

    init(url: URL = SettingsFile.defaultURL) {
        self.url = url
    }

    var corruptBackupURL: URL {
        url.deletingLastPathComponent().appending(path: "settings.corrupt.json")
    }

    func save(_ state: SavedState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Contents(state))

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func load() throws(SettingsLoadError) -> SavedState {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return SavedState()  // first launch
        } catch {
            throw SettingsLoadError(message: "Couldn't read \(url.path): \(error.localizedDescription)")
        }

        let contents: Contents
        do {
            contents = try JSONDecoder().decode(Contents.self, from: data)
        } catch {
            try? FileManager.default.removeItem(at: corruptBackupURL)
            try? FileManager.default.moveItem(at: url, to: corruptBackupURL)
            throw SettingsLoadError(
                message: "settings.json is not valid (\(error.localizedDescription)); moved to settings.corrupt.json"
            )
        }
        if contents.version > Self.currentVersion {
            Log.rules.error("settings.json is version \(contents.version), newer than \(Self.currentVersion); loading anyway")
        }
        Log.rules.info("Loaded \(contents.rules.count) rule(s) from \(self.url.path, privacy: .public)")
        return contents.state
    }

    /// The file's JSON.
    private struct Contents: Codable {
        var version: Int
        var rules: [Rule]
        /// Synthesized Codable uses `decodeIfPresent`/`encodeIfPresent` for optionals: missing loads as nil, nil is
        /// left out of the file.
        var activeAudioDevice: ActiveAudioDevice?
        /// nil when nothing is hidden, so the key is left out of the file.
        var hiddenDevices: [HiddenDevice]?
        /// nil when no input is hidden, so the key is left out of the file.
        var hiddenInputs: [HiddenDevice]?
        /// nil when no device has an icon or a name, so the key is left out of the file.
        var deviceSettings: [DeviceSettings]?
        /// Always written; nil only when loading a file from before settings existed.
        var settings: Settings?

        init(_ state: SavedState) {
            version = SettingsFile.currentVersion
            rules = state.rules.values.sorted { $0.bundleID < $1.bundleID }
            activeAudioDevice = state.activeAudioDevice
            hiddenDevices = state.hiddenDevices.isEmpty ? nil : state.hiddenDevices
            hiddenInputs = state.hiddenInputs.isEmpty ? nil : state.hiddenInputs
            deviceSettings = state.deviceSettings.isEmpty ? nil : state.deviceSettings
            settings = state.settings
        }

        /// A hand-edited file may list something twice: an app's last rule wins, a device's first entry (which keeps
        /// the order).
        var state: SavedState {
            SavedState(
                rules: Dictionary(rules.map { ($0.bundleID, $0) }, uniquingKeysWith: { _, last in last }),
                activeAudioDevice: activeAudioDevice,
                hiddenDevices: Self.firstPerDevice(hiddenDevices, by: \.deviceUID),
                hiddenInputs: Self.firstPerDevice(hiddenInputs, by: \.deviceUID),
                deviceSettings: Self.firstPerDevice(deviceSettings, by: \.deviceUID),
                settings: settings ?? Settings()
            )
        }

        private static func firstPerDevice<Entry>(_ list: [Entry]?, by uid: KeyPath<Entry, String>) -> [Entry] {
            var seen = Set<String>()
            return (list ?? []).filter { seen.insert($0[keyPath: uid]).inserted }
        }
    }
}
