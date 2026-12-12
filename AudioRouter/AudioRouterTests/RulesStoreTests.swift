import Foundation
import Testing
@testable import AudioRouter

struct RuleTests {
    @Test func volumeDefaultsToFullAndIsClamped() {
        #expect(Rule(bundleID: "a", deviceUID: "d").volume == 1)
        #expect(Rule(bundleID: "a", deviceUID: "d", volume: 1.5).volume == 1)
        #expect(Rule(bundleID: "a", deviceUID: "d", volume: .nan).volume == 1)
        var rule = Rule(bundleID: "a", deviceUID: "d")
        rule.volume = -2
        #expect(rule.volume == 0)
    }

    @Test func volumeRoundTripsAndOlderFilesLoadAtFullVolume() throws {
        let rule = Rule(bundleID: "com.apple.Music", deviceUID: "d", volume: 0.3)
        let decoded = try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule))
        #expect(decoded.volume == 0.3)

        let old = Data(#"{"bundleID":"com.apple.Music","deviceUID":"d"}"#.utf8)
        #expect(try JSONDecoder().decode(Rule.self, from: old).volume == 1)
    }

    @Test func mutingKeepsTheVolumeAndOlderFilesLoadUnmuted() throws {
        let rule = Rule(bundleID: "com.apple.Music", deviceUID: "d", volume: 0.4, muted: true)
        #expect(rule.effectiveVolume == 0)
        #expect(rule.volume == 0.4)
        var unmuted = rule
        unmuted.muted = false
        #expect(unmuted.effectiveVolume == 0.4)

        #expect(try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule)) == rule)
        let old = Data(#"{"bundleID":"com.apple.Music","deviceUID":"d","volume":0.4}"#.utf8)
        #expect(try JSONDecoder().decode(Rule.self, from: old).muted == false)
    }

    /// In the file, "follow the default" is a flag instead of a deviceUID, so fixed-device rules keep their old shape.
    @Test func followingTheDefaultIsStoredAsAFlag() throws {
        let rule = Rule(bundleID: "com.apple.Safari", output: .systemDefault, volume: 0.4)
        let data = try JSONEncoder().encode(rule)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["followsSystemDefault"] as? Bool == true)
        #expect(!json.keys.contains("deviceUID"))
        #expect(try JSONDecoder().decode(Rule.self, from: data) == rule)

        let fixed = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Rule(bundleID: "a", deviceUID: "d"))) as? [String: Any]
        #expect(fixed?["deviceUID"] as? String == "d")
        #expect(fixed?.keys.contains("followsSystemDefault") == false)
    }

    @Test func aRuleWithNoOutputDoesNotLoad() {
        let noOutput = Data(#"{"bundleID":"com.apple.Music","followsSystemDefault":false}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Rule.self, from: noOutput) }
    }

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

    // MARK: Active audio device (phase 10)

    @Test func activeAudioDeviceLoadsBackAndIsNilByDefault() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.activeAudioDevice == nil)

        let earpods = ActiveAudioDevice(deviceUID: "earpods", deviceName: "EarPods")
        try store.setActiveAudioDevice(earpods)
        #expect(store.activeAudioDevice == earpods)
        #expect(RulesStore(fileURL: fileURL).activeAudioDevice == earpods)
    }

    /// The reason `commit` writes everything: saving or removing a rule must not drop the active device, and setting
    /// the device must not drop the rules.
    @Test func rulesAndActiveAudioDeviceNeverOverwriteEachOther() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "earpods", deviceName: "EarPods"))
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "speakers"))
        try store.remove(bundleID: "com.apple.Music")
        try store.upsert(Rule(bundleID: "com.apple.Safari", output: .systemDefault))
        try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "speakers"))

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.activeAudioDevice == ActiveAudioDevice(deviceUID: "speakers"))
        #expect(reloaded.rules.keys.sorted() == ["com.apple.Safari"])
    }

    /// nil clears it, and a cleared device is left out of the file (not written as null).
    @Test func clearingTheActiveAudioDeviceRemovesItFromTheFile() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "earpods"))
        #expect(try String(contentsOf: fileURL, encoding: .utf8).contains("activeAudioDevice"))

        try store.setActiveAudioDevice(nil)
        #expect(store.activeAudioDevice == nil)
        #expect(try !String(contentsOf: fileURL, encoding: .utf8).contains("activeAudioDevice"))
        #expect(RulesStore(fileURL: fileURL).activeAudioDevice == nil)
    }

    @Test func handWrittenActiveAudioDeviceLoadsWithoutAName() throws {
        try write(#"{ "version": 1, "rules": [], "activeAudioDevice": { "deviceUID": "earpods" } }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.activeAudioDevice == ActiveAudioDevice(deviceUID: "earpods", deviceName: nil))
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
