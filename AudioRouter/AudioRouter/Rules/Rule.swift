/// "Route this app to this device" (or "…to whatever the default output is"): what the user asked for, persisted in
/// rules.json. One rule per app.
///
/// The Router (step 2.6) turns a rule into taps: a bundle tap for `tapBundleIDs`, plus an object tap for any
/// shared-helper processes attributed to the app (Safari's WebKit GPU process). See docs/spike-notes.md.
struct Rule: Codable, Hashable, Sendable, Identifiable {
    /// The app's bundle ID, e.g. "com.google.Chrome". Also the rule's identity.
    let bundleID: String
    /// Where the app's audio goes.
    var output: Output
    /// Display name, remembered so the UI can show it while the app isn't running.
    var appName: String?
    /// The app's own helper bundle IDs, learned from ProcessMonitor (e.g. "com.google.Chrome.helper"). Stored so the
    /// next launch taps them from the start. Kept sorted and unique, never containing `bundleID` itself.
    private(set) var helperBundleIDs: [String]
    /// Volume level 0…1 (1 = unchanged). Perceptual: 0.5 sounds about half as loud (see `VolumeControl`).
    var volume: Double {
        didSet { volume = Self.clampedVolume(volume) }
    }
    /// Silenced, without forgetting `volume`: unmuting brings back the same level.
    var muted: Bool

    /// What the engine plays: the volume, or silence while muted. Muting is just another level to the Router, so it
    /// fades through the same ramp and never rebuilds the tap.
    var effectiveVolume: Double { muted ? 0 : volume }

    var id: String { bundleID }

    /// The fixed device's UID, e.g. "BuiltInSpeakerDevice"; nil for a rule that follows the system default.
    var deviceUID: String? {
        if case .device(let uid) = output { uid } else { nil }
    }

    /// Everything the bundle tap should match. One tap can hold several bundle IDs (verified in step 2.2).
    var tapBundleIDs: [String] { [bundleID] + helperBundleIDs }

    init(bundleID: String, output: Output, appName: String? = nil, helperBundleIDs: [String] = [], volume: Double = 1,
         muted: Bool = false) {
        self.bundleID = bundleID
        self.output = output
        self.muted = muted
        self.appName = appName
        self.helperBundleIDs = Self.normalized(helperBundleIDs, excluding: bundleID)
        self.volume = Self.clampedVolume(volume)  // `didSet` doesn't run during init
    }

    /// A rule for a fixed device: the common case, so it keeps its own short form.
    init(bundleID: String, deviceUID: String, appName: String? = nil, helperBundleIDs: [String] = [], volume: Double = 1,
         muted: Bool = false) {
        self.init(bundleID: bundleID, output: .device(uid: deviceUID), appName: appName,
                  helperBundleIDs: helperBundleIDs, volume: volume, muted: muted)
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

    // In the file, the output is flat, so rules written before "follow the default" existed load unchanged:
    //   { "deviceUID": "BuiltInSpeakerDevice", … }     a fixed device
    //   { "followsSystemDefault": true, … }            the system default (no deviceUID)
    private enum CodingKeys: String, CodingKey {
        case bundleID, deviceUID, followsSystemDefault, appName, helperBundleIDs, volume, muted
    }

    /// Hand-written so older or hand-edited files load: `appName`, `helperBundleIDs`, `volume` and `muted` may be
    /// missing.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let output: Output
        if try container.decodeIfPresent(Bool.self, forKey: .followsSystemDefault) == true {
            output = .systemDefault
        } else {
            output = .device(uid: try container.decode(String.self, forKey: .deviceUID))
        }
        self.init(
            bundleID: try container.decode(String.self, forKey: .bundleID),
            output: output,
            appName: try container.decodeIfPresent(String.self, forKey: .appName),
            helperBundleIDs: try container.decodeIfPresent([String].self, forKey: .helperBundleIDs) ?? [],
            volume: try container.decodeIfPresent(Double.self, forKey: .volume) ?? 1,
            muted: try container.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bundleID, forKey: .bundleID)
        switch output {
        case .device(let uid): try container.encode(uid, forKey: .deviceUID)
        case .systemDefault: try container.encode(true, forKey: .followsSystemDefault)
        }
        try container.encodeIfPresent(appName, forKey: .appName)
        try container.encode(helperBundleIDs, forKey: .helperBundleIDs)
        try container.encode(volume, forKey: .volume)
        try container.encode(muted, forKey: .muted)
    }
}

extension Rule {
    /// Where a rule sends its app.
    enum Output: Hashable, Sendable, CustomStringConvertible {
        /// A fixed device. While it's unplugged the rule waits (status device-missing).
        case device(uid: String)
        /// Whatever is selected in System Settings ▸ Sound, following every change. Routing to the default looks
        /// pointless (the app plays there anyway), but it puts the app on a tap, which is what gives it a volume.
        case systemDefault

        /// The device UID to route to right now; nil if there is none (no default output at all).
        func resolvedUID(defaultOutputUID: String?) -> String? {
            switch self {
            case .device(let uid): uid
            case .systemDefault: defaultOutputUID
            }
        }

        var description: String {
            switch self {
            case .device(let uid): uid
            case .systemDefault: "system default"
            }
        }
    }
}
