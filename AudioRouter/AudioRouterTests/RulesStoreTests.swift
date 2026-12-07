import Foundation
import Testing
@testable import AudioRouter

struct RuleTests {
    @Test func helperIDsAreSortedUniqueAndNeverTheAppItself() {
        let rule = Rule(bundleID: "com.google.Chrome", deviceUID: "dev",
                        helperBundleIDs: ["z.helper", "com.google.Chrome", "a.helper", "z.helper"])
        #expect(rule.helperBundleIDs == ["a.helper", "z.helper"])
        #expect(rule.tapBundleIDs == ["com.google.Chrome", "a.helper", "z.helper"])
    }

    @Test func addingHelpersReportsWhetherAnythingChanged() {
        // Mutating calls can't go inside #expect (the macro sees `rule` as a constant), so call first, check after.
        var rule = Rule(bundleID: "com.google.Chrome", deviceUID: "dev")
        let addedNew = rule.addHelperBundleIDs(["com.google.Chrome.helper"])
        let addedKnown = rule.addHelperBundleIDs(["com.google.Chrome.helper"])  // already known
        let addedSelf = rule.addHelperBundleIDs(["com.google.Chrome"])          // the app itself is never a helper
        #expect(addedNew)
        #expect(!addedKnown)
        #expect(!addedSelf)
        #expect(rule.helperBundleIDs == ["com.google.Chrome.helper"])
    }
}

/// Every test gets its own temporary folder, never the real Application Support.
@MainActor
struct RulesStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "RulesStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { folder.appending(path: "rules.json") }

    private func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try json.write(to: fileURL, atomically: true, encoding: .utf8)
    }

    @Test func missingFileMeansNoRulesAndNoError() {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.rules.isEmpty)
        #expect(store.loadError == nil)
    }

    @Test func savedRulesLoadBack() throws {
        let store = RulesStore(fileURL: fileURL)  // the folder doesn't exist yet: saving must create it
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods", appName: "Music"))
        try store.upsert(Rule(bundleID: "com.google.Chrome", deviceUID: "speakers",
                              helperBundleIDs: ["com.google.Chrome.helper"]))

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.rules == store.rules)
        #expect(reloaded.rules["com.google.Chrome"]?.helperBundleIDs == ["com.google.Chrome.helper"])
    }

    @Test func upsertReplacesTheAppsRule() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "speakers"))
        #expect(store.rules.count == 1)
        #expect(RulesStore(fileURL: fileURL).rules["com.apple.Music"]?.deviceUID == "speakers")
    }

    @Test func removePersists() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))
        try store.remove(bundleID: "com.apple.Music")
        try store.remove(bundleID: "not.there")  // no error
        #expect(RulesStore(fileURL: fileURL).rules.isEmpty)
    }

    @Test func learnedHelpersPersistOnlyWhenNew() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.upsert(Rule(bundleID: "com.google.Chrome", deviceUID: "dev"))

        #expect(try store.addHelperBundleIDs(["com.google.Chrome.helper"], toRuleFor: "com.google.Chrome"))
        #expect(try !store.addHelperBundleIDs(["com.google.Chrome.helper"], toRuleFor: "com.google.Chrome"))
        #expect(try !store.addHelperBundleIDs(["x"], toRuleFor: "no.rule"))
        #expect(RulesStore(fileURL: fileURL).rules["com.google.Chrome"]?.helperBundleIDs == ["com.google.Chrome.helper"])
    }

    @Test func olderFileWithoutOptionalFieldsLoads() throws {
        try write(#"{ "version": 1, "rules": [ { "bundleID": "com.apple.Music", "deviceUID": "earpods" } ] }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.rules["com.apple.Music"] == Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))
    }

    @Test func corruptFileIsMovedAsideAndWeStartEmpty() throws {
        try write("{ this is not json")
        let store = RulesStore(fileURL: fileURL)

        #expect(store.rules.isEmpty)
        #expect(store.loadError != nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(try String(contentsOf: store.corruptBackupURL, encoding: .utf8) == "{ this is not json")
    }

    @Test func fileIsReadableJSONWithAVersion() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))

        let text = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(text.contains("\"version\" : 1"))
        #expect(text.contains("\n"))  // pretty-printed, one field per line
    }
}
