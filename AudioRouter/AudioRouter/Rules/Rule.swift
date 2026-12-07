/// "Route this app to this device": what the user asked for, persisted in rules.json. One rule per app.
///
/// The Router (step 2.6) turns a rule into taps: a bundle tap for `tapBundleIDs`, plus an object tap for any
/// shared-helper processes attributed to the app (Safari's WebKit GPU process). See docs/spike-notes.md.
struct Rule: Codable, Hashable, Sendable, Identifiable {
    /// The app's bundle ID, e.g. "com.google.Chrome". Also the rule's identity.
    let bundleID: String
    /// Stable UID of the output device, e.g. "BuiltInSpeakerDevice".
    var deviceUID: String
    /// Display name, remembered so the UI can show it while the app isn't running.
    var appName: String?
    /// The app's own helper bundle IDs, learned from ProcessMonitor (e.g. "com.google.Chrome.helper"). Stored so the
    /// next launch taps them from the start. Kept sorted and unique, never containing `bundleID` itself.
    private(set) var helperBundleIDs: [String]
    /// Volume level 0…1 (1 = unchanged). Perceptual: 0.5 sounds about half as loud (see `VolumeControl`).
    var volume: Double {
        didSet { volume = Self.clampedVolume(volume) }
    }

    var id: String { bundleID }

    /// Everything the bundle tap should match. One tap can hold several bundle IDs (verified in step 2.2).
    var tapBundleIDs: [String] { [bundleID] + helperBundleIDs }

    init(bundleID: String, deviceUID: String, appName: String? = nil, helperBundleIDs: [String] = [], volume: Double = 1) {
        self.bundleID = bundleID
        self.deviceUID = deviceUID
        self.appName = appName
        self.helperBundleIDs = Self.normalized(helperBundleIDs, excluding: bundleID)
        self.volume = Self.clampedVolume(volume)  // `didSet` doesn't run during init
    }

    /// 0…1; anything else (including NaN from a hand-edited file) becomes the nearest valid value, NaN → 1.
    static func clampedVolume(_ volume: Double) -> Double {
        volume.isNaN ? 1 : min(max(volume, 0), 1)
    }

    /// Adds newly learned helper IDs. Returns true if anything changed (so the caller knows to save and re-tap).
    mutating func addHelperBundleIDs(_ ids: some Sequence<String>) -> Bool {
        let merged = Self.normalized(helperBundleIDs + ids, excluding: bundleID)
        guard merged != helperBundleIDs else { return false }
        helperBundleIDs = merged
        return true
    }

    private static func normalized(_ ids: [String], excluding bundleID: String) -> [String] {
        Set(ids).subtracting([bundleID]).sorted()
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case bundleID, deviceUID, appName, helperBundleIDs, volume
    }

    /// Hand-written so older or hand-edited files load: `appName`, `helperBundleIDs` and `volume` may be missing.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            bundleID: try container.decode(String.self, forKey: .bundleID),
            deviceUID: try container.decode(String.self, forKey: .deviceUID),
            appName: try container.decodeIfPresent(String.self, forKey: .appName),
            helperBundleIDs: try container.decodeIfPresent([String].self, forKey: .helperBundleIDs) ?? [],
            volume: try container.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        )
    }
}
