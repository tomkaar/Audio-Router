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
///   "version" : 1
/// }
/// ```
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
        try commit(updated)
        Log.rules.info("Rule saved: \(rule.bundleID, privacy: .public) → \(rule.output.description, privacy: .public), volume \(Int((rule.volume * 100).rounded()))%\(rule.muted ? ", muted" : "")")
    }

    /// Removes the rule for `bundleID`. Removing a rule that doesn't exist is not an error.
    func remove(bundleID: String) throws {
        guard rules[bundleID] != nil else { return }
        var updated = rules
        updated[bundleID] = nil
        try commit(updated)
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

    // MARK: - Persistence

    private struct FileContents: Codable {
        var version: Int
        var rules: [Rule]
    }

    /// Writes `updated` to disk, then publishes it. Throws without publishing if the write fails.
    private func commit(_ updated: [String: Rule]) throws {
        let contents = FileContents(
            version: Self.currentVersion,
            rules: updated.values.sorted { $0.bundleID < $1.bundleID }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(contents)

        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
        rules = updated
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
            loadError = nil
            Log.rules.info("Loaded \(self.rules.count) rule(s) from \(self.fileURL.path, privacy: .public)")
        } catch {
            fail("rules.json is not valid (\(error.localizedDescription)); moved to rules.corrupt.json", moveAside: true)
        }
    }

    private func fail(_ message: String, moveAside: Bool) {
        rules = [:]
        loadError = message
        Log.rules.error("\(message, privacy: .public)")
        guard moveAside else { return }
        try? FileManager.default.removeItem(at: corruptBackupURL)
        try? FileManager.default.moveItem(at: fileURL, to: corruptBackupURL)
    }
}
