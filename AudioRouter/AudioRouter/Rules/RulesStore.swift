import Foundation
import Observation

/// The saved rules, backed by `~/Library/Application Support/AudioRouter/rules.json`.
///
/// File format (pretty-printed, sorted keys, so it's pleasant to read and edit by hand):
/// ```json
/// {
///   "rules" : [
///     { "appName" : "Music", "bundleID" : "com.apple.Music", "deviceUID" : "AppleUSBAudioEngine:…", "helperBundleIDs" : [ ], "volume" : 1 },
///     { "appName" : "Safari", "bundleID" : "com.apple.Safari", "followsSystemDefault" : true, "helperBundleIDs" : [ ], "volume" : 0.4 }
///   ],
///   "activeAudioDevice" : { "deviceName" : "EarPods", "deviceUID" : "AppleUSBAudioEngine:…" },
///   "version" : 1
/// }
/// ```
///
/// `activeAudioDevice` (phase 10) is optional and left out when not set, so files from before it load unchanged and
/// the version stays 1.
///
/// Guarantees:
/// - **Atomic writes**: `.atomic` writes to a temporary file and renames it over the old one, so a crash mid-write
///   leaves either the old or the new file, never half of one.
/// - **Save first, then publish**: if writing fails, the method throws and `rules` stays as it is on disk.
/// - **Tolerant load**: a missing file means "no rules yet". A file that can't be decoded is moved aside to
///   `rules.corrupt.json` (so the next save can't destroy it) and we start empty, with `loadError` set.
@MainActor
@Observable
final class RulesStore {
    /// Keyed by app bundle ID: at most one rule per app.
    private(set) var rules: [String: Rule] = [:]
    /// The device the volume keys control instead of the default output; nil = the keys do what macOS does.
    private(set) var activeAudioDevice: ActiveAudioDevice?
    /// Why the last load failed, if it did (shown in the menu).
    private(set) var loadError: String?

    let fileURL: URL

    static let currentVersion = 1

    /// `~/Library/Application Support/AudioRouter/rules.json`.
    static var defaultFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "AudioRouter", directoryHint: .isDirectory)
            .appending(path: "rules.json")
    }

    init(fileURL: URL = RulesStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    var corruptBackupURL: URL {
        fileURL.deletingLastPathComponent().appending(path: "rules.corrupt.json")
    }

    // MARK: - Changes

    /// Adds or replaces the rule for `rule.bundleID`.
    func upsert(_ rule: Rule) throws {
        var updated = rules
        updated[rule.bundleID] = rule
        try commit(rules: updated)
        Log.rules.info("Rule saved: \(rule.bundleID, privacy: .public) → \(rule.output.description, privacy: .public), volume \(Int((rule.volume * 100).rounded()))%\(rule.muted ? ", muted" : "")")
    }

    /// Removes the rule for `bundleID`. Removing a rule that doesn't exist is not an error.
    func remove(bundleID: String) throws {
        guard rules[bundleID] != nil else { return }
        var updated = rules
        updated[bundleID] = nil
        try commit(rules: updated)
        Log.rules.info("Rule removed: \(bundleID, privacy: .public)")
    }

    /// Records helper bundle IDs learned for an app. Saves only if something actually changed.
    /// - Returns: true if the rule changed (the Router then rebuilds the bundle tap).
    @discardableResult
    func addHelperBundleIDs(_ ids: [String], toRuleFor bundleID: String) throws -> Bool {
        guard var rule = rules[bundleID], rule.addHelperBundleIDs(ids) else { return false }
        try upsert(rule)
        return true
    }

    /// Sets the device the volume keys control, or clears it with nil. Setting the same value again doesn't write.
    func setActiveAudioDevice(_ device: ActiveAudioDevice?) throws {
        guard device != activeAudioDevice else { return }
        try commit(activeAudioDevice: .some(device))
        if let device {
            Log.rules.info("Active audio device: \(device.deviceUID, privacy: .public)")
        } else {
            Log.rules.info("Active audio device cleared")
        }
    }

    // MARK: - Persistence

    private struct FileContents: Codable {
        var version: Int
        var rules: [Rule]
        /// Synthesized Codable uses `decodeIfPresent`/`encodeIfPresent` for optionals: missing loads as nil, nil is
        /// left out of the file.
        var activeAudioDevice: ActiveAudioDevice?
    }

    /// Writes the whole file, then publishes it. Throws without publishing if the write fails.
    ///
    /// Every change goes through here and the file always holds *everything*: each parameter defaults to the current
    /// value, so saving a rule can never drop the active device, and the other way round.
    /// `activeAudioDevice` is a double optional: `nil` = keep the current one, `.some(nil)` = clear it.
    private func commit(rules updatedRules: [String: Rule]? = nil,
                        activeAudioDevice updatedDevice: ActiveAudioDevice?? = nil) throws {
        let newRules = updatedRules ?? rules
        let newDevice = updatedDevice ?? activeAudioDevice
        let contents = FileContents(
            version: Self.currentVersion,
            rules: newRules.values.sorted { $0.bundleID < $1.bundleID },
            activeAudioDevice: newDevice
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(contents)

        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
        // Assign only what changed: each assignment to an observed property notifies (a reconcile, an SSE event).
        if updatedRules != nil { rules = newRules }
        if updatedDevice != nil { activeAudioDevice = newDevice }
    }

    private func load() {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            rules = [:]  // first launch
            return
        } catch {
            fail("Couldn't read \(fileURL.path): \(error.localizedDescription)", moveAside: false)
            return
        }

        do {
            let contents = try JSONDecoder().decode(FileContents.self, from: data)
            if contents.version > Self.currentVersion {
                Log.rules.error("rules.json is version \(contents.version), newer than \(Self.currentVersion); loading anyway")
            }
            // If a hand-edited file lists an app twice, the last entry wins.
            rules = Dictionary(contents.rules.map { ($0.bundleID, $0) }, uniquingKeysWith: { _, last in last })
            activeAudioDevice = contents.activeAudioDevice
            loadError = nil
            Log.rules.info("Loaded \(self.rules.count) rule(s) from \(self.fileURL.path, privacy: .public)")
            if let device = activeAudioDevice {
                Log.rules.info("Active audio device: \(device.deviceUID, privacy: .public)")
            }
        } catch {
            fail("rules.json is not valid (\(error.localizedDescription)); moved to rules.corrupt.json", moveAside: true)
        }
    }

    private func fail(_ message: String, moveAside: Bool) {
        rules = [:]
        activeAudioDevice = nil
        loadError = message
        Log.rules.error("\(message, privacy: .public)")
        guard moveAside else { return }
        try? FileManager.default.removeItem(at: corruptBackupURL)
        try? FileManager.default.moveItem(at: fileURL, to: corruptBackupURL)
    }
}
