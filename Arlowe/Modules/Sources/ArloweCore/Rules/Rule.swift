/// "Route this app to this device" (or "…to whatever the default output is", or to several devices at once): what the
/// user asked for, persisted in settings.json. One rule per app.
///
/// The Router (step 2.6) turns a rule into taps: a bundle tap for `tapBundleIDs`, plus an object tap for any
/// shared-helper processes attributed to the app (Safari's WebKit GPU process). See the spike notes (docs/spike-notes.md, in git history before 2026-12-23).
/// Since phase 11 that happens once per destination: each device gets its own, independent route (spike 11.1).
public struct Rule: Codable, Hashable, Sendable, Identifiable {
    /// The app's bundle ID, e.g. "com.google.Chrome". Also the rule's identity.
    public let bundleID: String
    /// Where the app plays, each with its own level. The first is the rule's **main** destination: the one `output`,
    /// `volume` and `muted` read and write, and the one an older helper (or a client that only knows one device)
    /// sees. Never empty, and no output appears twice (`set` and `remove` keep it that way).
    public private(set) var destinations: [Destination]
    /// Display name, remembered so the UI can show it while the app isn't running.
    public var appName: String?
    /// The app's own helper bundle IDs, learned from ProcessMonitor (e.g. "com.google.Chrome.helper"). Stored so the
    /// next launch taps them from the start. Kept sorted and unique, never containing `bundleID` itself.
    public private(set) var helperBundleIDs: [String]

    public var id: String { bundleID }

    /// Everything the bundle tap should match. One tap can hold several bundle IDs (verified in step 2.2).
    var tapBundleIDs: [String] { [bundleID] + helperBundleIDs }

    public init(bundleID: String, output: Output, appName: String? = nil, helperBundleIDs: [String] = [], volume: Double = 1,
         muted: Bool = false, extraDestinations: [Destination] = []) {
        self.bundleID = bundleID
        self.destinations = Self.normalized([Destination(output: output, volume: volume, muted: muted)] + extraDestinations)
        self.appName = appName
        self.helperBundleIDs = Self.normalized(helperBundleIDs, excluding: bundleID)
    }

    /// A rule for a fixed device: the common case, so it keeps its own short form.
    public init(bundleID: String, deviceUID: String, appName: String? = nil, helperBundleIDs: [String] = [], volume: Double = 1,
         muted: Bool = false, extraDestinations: [Destination] = []) {
        self.init(bundleID: bundleID, output: .device(uid: deviceUID), appName: appName,
                  helperBundleIDs: helperBundleIDs, volume: volume, muted: muted, extraDestinations: extraDestinations)
    }

    // MARK: The main destination

    // Shortcuts to `destinations[0]`. Everything written before phase 11 (Router, API, menu) reads a rule through
    // these, and keeps working unchanged until it learns about the others.

    /// Where the main destination goes. Setting it to an output that's already an extra destination removes that
    /// extra (an output appears only once); the main destination keeps its own volume and mute.
    public var output: Output {
        get { destinations[0].output }
        set {
            destinations[0].output = newValue
            destinations = Self.normalized(destinations)
        }
    }

    /// The main destination's volume level 0…1 (1 = unchanged). Perceptual: 0.5 sounds about half as loud (see
    /// `VolumeControl`).
    public var volume: Double {
        get { destinations[0].volume }
        set { destinations[0].volume = newValue }
    }

    /// The main destination is silenced, without forgetting `volume`.
    public var muted: Bool {
        get { destinations[0].muted }
        set { destinations[0].muted = newValue }
    }

    /// What the engine plays on the main destination.
    var effectiveVolume: Double { destinations[0].effectiveVolume }

    /// The main destination's fixed device UID, e.g. "BuiltInSpeakerDevice"; nil when it follows the system default.
    public var deviceUID: String? { output.deviceUID }

    // MARK: Several destinations

    /// The destinations after the main one.
    public var extraDestinations: ArraySlice<Destination> { destinations.dropFirst() }

    public func destination(for output: Output) -> Destination? {
        destinations.first { $0.output == output }
    }

    /// Adds `destination` at the end, or replaces the one with the same output (keeping its place, so changing the
    /// main destination's volume this way keeps it the main one).
    /// - Returns: true if anything changed.
    @discardableResult
    public mutating func set(_ destination: Destination) -> Bool {
        if let index = destinations.firstIndex(where: { $0.output == destination.output }) {
            guard destinations[index] != destination else { return false }
            destinations[index] = destination
        } else {
            destinations.append(destination)
        }
        return true
    }

    /// Makes `output` the only destination. One it already plays on keeps its own level; a new one takes over the main
    /// destination's, so moving an app to other headphones doesn't reset how loud it is.
    public mutating func playOnly(on output: Output) {
        let level = destination(for: output) ?? destinations[0]
        destinations = [Destination(output: output, volume: level.volume, muted: level.muted)]
    }

    /// Sets the volume of the destination for `output`, or of every one when nil. Always unmutes what it sets, like the
    /// volume keys: whoever picks a volume expects to hear it.
    public mutating func setVolume(_ volume: Double, on output: Output? = nil) {
        for index in destinations.indices where output == nil || destinations[index].output == output {
            destinations[index].volume = volume  // clamped to 0…1 by Destination
            destinations[index].muted = false
        }
    }

    /// Mutes or unmutes every destination. Each keeps its own volume.
    public mutating func setMuted(_ muted: Bool) {
        for index in destinations.indices { destinations[index].muted = muted }
    }

    /// Removes the destination for `output`. Removing the main one makes the next one main. The last one can't be
    /// removed: a rule without destinations means "no rule", so the caller removes the whole rule instead.
    /// - Returns: true if it was removed; false if there was none for `output`, or it's the only one.
    @discardableResult
    public mutating func remove(_ output: Output) -> Bool {
        guard destinations.count > 1, let index = destinations.firstIndex(where: { $0.output == output }) else {
            return false
        }
        destinations.remove(at: index)
        return true
    }

    // MARK: Helpers

    /// Adds newly learned helper IDs. Returns true if anything changed (so the caller knows to save and re-tap).
    public mutating func addHelperBundleIDs(_ ids: some Sequence<String>) -> Bool {
        let merged = Self.normalized(helperBundleIDs + ids, excluding: bundleID)
        guard merged != helperBundleIDs else { return false }
        helperBundleIDs = merged
        return true
    }

    private static func normalized(_ ids: [String], excluding bundleID: String) -> [String] {
        Set(ids).subtracting([bundleID]).sorted()
    }

    /// Keeps the first destination of each output, in order: what the user set first wins over a later duplicate
    /// (from a hand-edited file, or `output` being set to an extra's device).
    private static func normalized(_ destinations: [Destination]) -> [Destination] {
        var seen: Set<Output> = []
        return destinations.filter { seen.insert($0.output).inserted }
    }

    /// 0…1; anything else (including NaN from a hand-edited file) becomes the nearest valid value, NaN → 1.
    static func clampedVolume(_ volume: Double) -> Double {
        volume.isNaN ? 1 : min(max(volume, 0), 1)
    }

    // MARK: Codable

    // In the file, the main destination is flat, exactly as before phase 11, so older files load unchanged and an
    // older helper reading a newer file still plays the main destination (it ignores the key it doesn't know):
    //   { "deviceUID": "BuiltInSpeakerDevice", "volume": 1, "muted": false, … }       a fixed device
    //   { "followsSystemDefault": true, … }                                           the system default
    //   { …, "extraOutputs": [ { "deviceUID": "…", "volume": 0.5, "muted": false } ] } more devices (only if any)
    private enum CodingKeys: String, CodingKey {
        case bundleID, appName, helperBundleIDs, extraOutputs
    }

    /// Hand-written so older or hand-edited files load: `appName`, `helperBundleIDs`, `volume`, `muted` and
    /// `extraOutputs` may be missing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let main = try Destination(from: decoder)  // the flat fields, from the same object
        self.init(
            bundleID: try container.decode(String.self, forKey: .bundleID),
            output: main.output,
            appName: try container.decodeIfPresent(String.self, forKey: .appName),
            helperBundleIDs: try container.decodeIfPresent([String].self, forKey: .helperBundleIDs) ?? [],
            volume: main.volume,
            muted: main.muted,
            extraDestinations: try container.decodeIfPresent([Destination].self, forKey: .extraOutputs) ?? []
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bundleID, forKey: .bundleID)
        try destinations[0].encode(to: encoder)  // flat, into the same object
        try container.encodeIfPresent(appName, forKey: .appName)
        try container.encode(helperBundleIDs, forKey: .helperBundleIDs)
        if !extraDestinations.isEmpty {
            try container.encode(Array(extraDestinations), forKey: .extraOutputs)
        }
    }
}

extension Rule {
    /// Where a rule sends its app.
    public enum Output: Hashable, Sendable, CustomStringConvertible {
        /// A fixed device. While it's unplugged the rule waits (status device-missing).
        case device(uid: String)
        /// Whatever is selected in System Settings ▸ Sound, following every change. Routing to the default looks
        /// pointless (the app plays there anyway), but it puts the app on a tap, which is what gives it a volume.
        case systemDefault

        /// The device UID to route to right now; nil if there is none (no default output at all).
        public func resolvedUID(defaultOutputUID: String?) -> String? {
            switch self {
            case .device(let uid): uid
            case .systemDefault: defaultOutputUID
            }
        }

        /// The fixed device's UID; nil for the system default.
        public var deviceUID: String? {
            if case .device(let uid) = self { uid } else { nil }
        }

        public var description: String {
            switch self {
            case .device(let uid): uid
            case .systemDefault: "system default"
            }
        }
    }

    /// One place a rule plays its app, with its own level: each destination is its own route, so each can be louder,
    /// quieter or muted without touching the others (spike 11.1f).
    ///
    /// Note: `.systemDefault` and `.device(uid:)` of the device that's currently the default are different outputs
    /// here, but resolve to the same device. The Router plays such a pair once (step 11.3), not twice.
    public struct Destination: Codable, Hashable, Sendable {
        public var output: Output
        /// Volume level 0…1 (1 = unchanged). Perceptual: 0.5 sounds about half as loud (see `VolumeControl`).
        public var volume: Double {
            didSet { volume = Rule.clampedVolume(volume) }
        }
        /// Silenced, without forgetting `volume`: unmuting brings back the same level.
        public var muted: Bool

        /// What the engine plays: the volume, or silence while muted. Muting is just another level to the Router, so
        /// it fades through the same ramp and never rebuilds the tap.
        var effectiveVolume: Double { muted ? 0 : volume }

        public init(output: Output, volume: Double = 1, muted: Bool = false) {
            self.output = output
            self.volume = Rule.clampedVolume(volume)  // `didSet` doesn't run during init
            self.muted = muted
        }

        // The same flat fields as a rule's main destination (which is written with these, into the rule's object).
        private enum CodingKeys: String, CodingKey {
            case deviceUID, followsSystemDefault, volume, muted
        }

        /// `volume` and `muted` may be missing (older files); the output may not.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let output: Output = if try container.decodeIfPresent(Bool.self, forKey: .followsSystemDefault) == true {
                .systemDefault
            } else {
                .device(uid: try container.decode(String.self, forKey: .deviceUID))
            }
            self.init(output: output,
                      volume: try container.decodeIfPresent(Double.self, forKey: .volume) ?? 1,
                      muted: try container.decodeIfPresent(Bool.self, forKey: .muted) ?? false)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch output {
            case .device(let uid): try container.encode(uid, forKey: .deviceUID)
            case .systemDefault: try container.encode(true, forKey: .followsSystemDefault)
            }
            try container.encode(volume, forKey: .volume)
            try container.encode(muted, forKey: .muted)
        }
    }
}
