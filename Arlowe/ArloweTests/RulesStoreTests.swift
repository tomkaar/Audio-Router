import AppKit
import ArloweContracts
import Foundation
import Testing
@testable import Arlowe
@testable import ArloweCore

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

    // MARK: Several destinations (phase 11)

    private static let earPods = Rule.Output.device(uid: "earpods")
    private static let headphones = Rule.Output.device(uid: "bt")

    /// A rule with one device is written exactly as before phase 11: no new key, so older helpers read it unchanged.
    @Test func aOneDeviceRuleKeepsTheOldFileShape() throws {
        let data = try JSONEncoder().encode(Rule(bundleID: "a", deviceUID: "d", volume: 0.5))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(json.keys) == ["bundleID", "deviceUID", "helperBundleIDs", "volume", "muted"])
    }

    /// Extras go in `extraOutputs`, each with the same fields as the main destination; the main one stays flat.
    @Test func extraDestinationsRoundTripAsExtraOutputs() throws {
        let rule = Rule(bundleID: "com.spotify.client", output: .systemDefault, volume: 0.8, extraDestinations: [
            .init(output: Self.earPods, volume: 0.5, muted: true),
            .init(output: Self.headphones),
        ])
        let data = try JSONEncoder().encode(rule)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["followsSystemDefault"] as? Bool == true)
        #expect(json["volume"] as? Double == 0.8)
        let extras = try #require(json["extraOutputs"] as? [[String: Any]])
        #expect(extras.count == 2)
        #expect(extras[0]["deviceUID"] as? String == "earpods")
        #expect(extras[0]["volume"] as? Double == 0.5)
        #expect(extras[0]["muted"] as? Bool == true)

        let decoded = try JSONDecoder().decode(Rule.self, from: data)
        #expect(decoded == rule)
        #expect(decoded.destinations.map(\.output) == [.systemDefault, Self.earPods, Self.headphones])
    }

    /// A hand-edited file: extras may leave out volume and mute, and an output listed twice keeps its first entry.
    @Test func handWrittenExtrasLoadWithDefaultsAndWithoutDuplicates() throws {
        let file = Data(#"""
            {"bundleID":"com.apple.Music","deviceUID":"d","volume":0.3,
             "extraOutputs":[{"deviceUID":"earpods"},{"deviceUID":"d","volume":0.9},{"deviceUID":"earpods","volume":0.1},
                             {"followsSystemDefault":true,"volume":7}]}
            """#.utf8)
        let rule = try JSONDecoder().decode(Rule.self, from: file)
        #expect(rule.destinations == [
            .init(output: .device(uid: "d"), volume: 0.3),
            .init(output: Self.earPods),
            .init(output: .systemDefault, volume: 1),  // clamped
        ])
    }

    /// Like the main destination, an extra without an output is an error, not a guess.
    @Test func anExtraWithNoOutputDoesNotLoad() {
        let file = Data(#"{"bundleID":"a","deviceUID":"d","extraOutputs":[{"volume":0.5}]}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Rule.self, from: file) }
    }

    /// `output`, `volume` and `muted` are the main destination's; the extras keep their own levels.
    @Test func theShortcutsChangeOnlyTheMainDestination() {
        var rule = Rule(bundleID: "a", deviceUID: "d", extraDestinations: [.init(output: Self.earPods, volume: 0.5)])
        rule.volume = 0.2
        rule.muted = true
        #expect(rule.effectiveVolume == 0)
        #expect(rule.destination(for: Self.earPods) == .init(output: Self.earPods, volume: 0.5))
        #expect(rule.extraDestinations.map(\.output) == [Self.earPods])
    }

    /// Routing the main destination to a device that's already an extra merges the two: the device plays once,
    /// at the main destination's level.
    @Test func movingTheMainOutputOntoAnExtraMergesThem() {
        var rule = Rule(bundleID: "a", deviceUID: "d", volume: 0.7, extraDestinations: [
            .init(output: Self.earPods, volume: 0.2), .init(output: Self.headphones),
        ])
        rule.output = Self.earPods
        #expect(rule.destinations == [.init(output: Self.earPods, volume: 0.7), .init(output: Self.headphones)])
    }

    @Test func setAddsAtTheEndOrReplacesInPlace() {
        var rule = Rule(bundleID: "a", deviceUID: "d")
        let added = rule.set(.init(output: Self.earPods, volume: 0.5))
        let unchanged = rule.set(.init(output: Self.earPods, volume: 0.5))
        let mainChanged = rule.set(.init(output: .device(uid: "d"), volume: 0.3))
        #expect(added)
        #expect(!unchanged)
        #expect(mainChanged)
        #expect(rule.destinations == [.init(output: .device(uid: "d"), volume: 0.3), .init(output: Self.earPods, volume: 0.5)])
    }

    /// Removing the main destination promotes the next; the last one stays (the caller removes the rule instead).
    @Test func removeKeepsAtLeastOneDestination() {
        var rule = Rule(bundleID: "a", deviceUID: "d", extraDestinations: [.init(output: Self.earPods, volume: 0.5)])
        let missing = rule.remove(Self.headphones)
        let main = rule.remove(.device(uid: "d"))
        let last = rule.remove(Self.earPods)
        #expect(!missing)
        #expect(main)
        #expect(!last)
        #expect(rule.output == Self.earPods)
        #expect(rule.volume == 0.5)
    }
}

/// The store's own promises, on a storage in memory.
@MainActor
struct RulesStoreSavingTests {
    let storage = FakeSettingsStorage()

    /// Save first, then publish: a failed save leaves everything as it was, so what's shown is what's saved.
    @Test func aFailedSaveChangesNothing() throws {
        let store = RulesStore(storage: storage)
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))
        let before = storage.saved
        storage.failsToSave = true

        #expect(throws: FakeSettingsStorage.SaveFailure.self) {
            try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "speakers"))
        }
        #expect(throws: FakeSettingsStorage.SaveFailure.self) { try store.remove(bundleID: "com.apple.Music") }
        #expect(throws: FakeSettingsStorage.SaveFailure.self) { try store.hide(HiddenDevice(deviceUID: "lg")) }
        #expect(throws: FakeSettingsStorage.SaveFailure.self) { try store.setSettings(Settings(showVolumeHUD: false)) }

        #expect(store.rules["com.apple.Music"]?.deviceUID == "earpods")
        #expect(store.hiddenDevices.isEmpty)
        #expect(store.settings == Settings())
        #expect(storage.saved == before)
    }

    /// A drag saves nothing until it ends; any other change in the meantime saves it too.
    @Test func aPreviewIsSavedWithTheNextSave() throws {
        let store = RulesStore(storage: storage)
        var rule = Rule(bundleID: "com.apple.Music", deviceUID: "earpods")
        try store.upsert(rule)
        rule.volume = 0.4
        store.preview(rule)
        #expect(store.rules["com.apple.Music"]?.volume == 0.4)
        #expect(storage.saved.rules["com.apple.Music"]?.volume == 1)
        try store.hide(HiddenDevice(deviceUID: "lg"))
        #expect(storage.saved.rules["com.apple.Music"]?.volume == 0.4)
    }

    /// Only what changed notifies: hiding a device mustn't make the Router (which observes `rules`) reconcile.
    @Test func aChangeNotifiesOnlyItsOwnObservers() throws {
        final class Flag: @unchecked Sendable { var fired = false }
        let store = RulesStore(storage: storage)
        let (rules, hidden) = (Flag(), Flag())
        withObservationTracking { _ = store.rules } onChange: { rules.fired = true }
        withObservationTracking { _ = store.hiddenDevices } onChange: { hidden.fired = true }
        try store.hide(HiddenDevice(deviceUID: "lg"))
        #expect(hidden.fired)
        #expect(!rules.fired)
    }

    @Test func aFailedLoadStartsEmptyAndSaysWhy() {
        storage.loadError = SettingsLoadError(message: "Nope")
        let store = RulesStore(storage: storage)
        #expect(store.loadError == "Nope")
        #expect(store.rules.isEmpty)
        #expect(storage.saveCount == 0)
    }
}

private extension RulesStore {
    /// A store on a file, as in the app.
    convenience init(fileURL: URL) {
        self.init(storage: SettingsFile(url: fileURL))
    }
}

/// The store on a real settings.json: what's written, and how files from before (or edited by hand) load. Every test
/// gets its own temporary folder, never the real Application Support.
@MainActor
struct RulesStoreTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "RulesStoreTests-\(UUID().uuidString)")
    private var fileURL: URL { folder.appending(path: "settings.json") }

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

    // MARK: Hidden devices

    @Test func hiddenDevicesLoadBackInOrderAndAreEmptyByDefault() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.hiddenDevices.isEmpty)

        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: "LG ULTRAGEAR"))
        try store.hide(HiddenDevice(deviceUID: "hdmi", deviceName: "TV"))
        #expect(store.isHidden(deviceUID: "lg"))
        #expect(!store.isHidden(deviceUID: "earpods"))
        #expect(RulesStore(fileURL: fileURL).hiddenDevices == [
            HiddenDevice(deviceUID: "lg", deviceName: "LG ULTRAGEAR"),
            HiddenDevice(deviceUID: "hdmi", deviceName: "TV"),
        ])
    }

    /// Hiding again keeps one entry in its place: a new name replaces the old one, no name keeps the known one.
    @Test func hidingAgainUpdatesTheNameInPlace() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: "LG"))
        try store.hide(HiddenDevice(deviceUID: "tv", deviceName: "TV"))
        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: "LG ULTRAGEAR"))
        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: nil))
        #expect(store.hiddenDevices == [HiddenDevice(deviceUID: "lg", deviceName: "LG ULTRAGEAR"),
                                        HiddenDevice(deviceUID: "tv", deviceName: "TV")])
    }

    /// Showing the last one again leaves the key out of the file; showing one that isn't hidden is fine.
    @Test func unhidingRemovesItAndAnEmptyListIsLeftOutOfTheFile() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: "LG ULTRAGEAR"))
        #expect(try String(contentsOf: fileURL, encoding: .utf8).contains("hiddenDevices"))

        try store.unhide(deviceUID: "not-hidden")
        try store.unhide(deviceUID: "lg")
        #expect(store.hiddenDevices.isEmpty)
        #expect(try !String(contentsOf: fileURL, encoding: .utf8).contains("hiddenDevices"))
        #expect(RulesStore(fileURL: fileURL).hiddenDevices.isEmpty)
    }

    @Test func rulesActiveDeviceAndHiddenDevicesNeverOverwriteEachOther() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.hide(HiddenDevice(deviceUID: "lg"))
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "speakers"))
        try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "earpods"))
        try store.hide(HiddenDevice(deviceUID: "tv"))

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.hiddenDevices.map(\.deviceUID) == ["lg", "tv"])
        #expect(reloaded.rules.keys.sorted() == ["com.apple.Music"])
        #expect(reloaded.activeAudioDevice == ActiveAudioDevice(deviceUID: "earpods"))
    }

    /// Hidden inputs are their own list: hiding one side of a device leaves the other alone, both load back, and each
    /// survives changes to the other (and to everything else).
    @Test func hiddenInputsAreSeparateFromHiddenOutputs() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.hiddenInputs.isEmpty)
        try store.hideInput(HiddenDevice(deviceUID: "earpods", deviceName: "EarPods"))
        #expect(store.isInputHidden(deviceUID: "earpods"))
        #expect(!store.isHidden(deviceUID: "earpods"))

        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: "LG"))
        try store.hideInput(HiddenDevice(deviceUID: "zoom", deviceName: nil))
        try store.hideInput(HiddenDevice(deviceUID: "earpods", deviceName: nil))  // again, unplugged: name kept
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "speakers"))

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.hiddenInputs == [HiddenDevice(deviceUID: "earpods", deviceName: "EarPods"),
                                          HiddenDevice(deviceUID: "zoom")])
        #expect(reloaded.hiddenDevices == [HiddenDevice(deviceUID: "lg", deviceName: "LG")])

        try reloaded.unhideInput(deviceUID: "earpods")
        try reloaded.unhideInput(deviceUID: "never-hidden")  // not an error
        try reloaded.unhideInput(deviceUID: "zoom")
        #expect(reloaded.hiddenInputs.isEmpty)
        #expect(reloaded.isHidden(deviceUID: "lg"))
        #expect(try !String(contentsOf: fileURL, encoding: .utf8).contains("hiddenInputs"))
    }

    @Test func handWrittenHiddenInputsLoadWithoutDuplicates() throws {
        try write(#"{ "version": 1, "rules": [], "hiddenInputs": [ { "deviceUID": "zoom" }, { "deviceUID": "zoom", "deviceName": "Again" } ] }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.hiddenInputs == [HiddenDevice(deviceUID: "zoom")])
    }

    @Test func handWrittenHiddenDevicesLoadWithoutNamesAndWithoutDuplicates() throws {
        try write(#"{ "version": 1, "rules": [], "hiddenDevices": [ { "deviceUID": "lg" }, { "deviceUID": "tv" }, { "deviceUID": "lg", "deviceName": "Again" } ] }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.hiddenDevices == [HiddenDevice(deviceUID: "lg"), HiddenDevice(deviceUID: "tv")])
    }

    // MARK: Device settings (icons and names)

    @Test func deviceSettingsLoadBackAndAreEmptyByDefault() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.deviceSettings.isEmpty)
        #expect(store.icon(forDeviceUID: "earpods") == nil)

        try store.setIcon(.earbuds, deviceUID: "earpods", deviceName: "EarPods")
        try store.setIcon(.homePod, deviceUID: "homepod", deviceName: "Kitchen")
        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.icon(forDeviceUID: "earpods") == .earbuds)
        #expect(reloaded.icon(forDeviceUID: "homepod") == .homePod)
        #expect(reloaded.deviceSettings == [
            DeviceSettings(deviceUID: "earpods", deviceName: "EarPods", icon: "earbuds"),
            DeviceSettings(deviceUID: "homepod", deviceName: "Kitchen", icon: "homePod"),
        ])
    }

    /// Another icon replaces the entry in its place; picked again while unplugged (no name), the known name stays.
    @Test func pickingAnotherIconUpdatesTheEntryInPlace() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setIcon(.earbuds, deviceUID: "earpods", deviceName: "EarPods")
        try store.setIcon(.tv, deviceUID: "lg", deviceName: "LG")
        try store.setIcon(.headphones, deviceUID: "earpods", deviceName: nil)
        #expect(store.deviceSettings == [
            DeviceSettings(deviceUID: "earpods", deviceName: "EarPods", icon: "headphones"),
            DeviceSettings(deviceUID: "lg", deviceName: "LG", icon: "tv"),
        ])
    }

    /// Back to automatic removes the icon but keeps macOS's name, remembered for while the device is unplugged.
    @Test func automaticRemovesTheIconAndKeepsTheRememberedName() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setIcon(.tv, deviceUID: "lg", deviceName: "LG")
        #expect(try String(contentsOf: fileURL, encoding: .utf8).contains(#""icon" : "tv""#))

        try store.setIcon(nil, deviceUID: "never-picked", deviceName: nil)
        try store.setIcon(nil, deviceUID: "lg", deviceName: "LG")
        #expect(store.deviceSettings == [DeviceSettings(deviceUID: "lg", deviceName: "LG")])
        #expect(try !String(contentsOf: fileURL, encoding: .utf8).contains(#""icon""#))
    }

    /// An entry with nothing left in it (picked while unplugged, never named by macOS) goes; the last one gone leaves
    /// the key out of the file.
    @Test func anEmptyEntryGoesAndAnEmptyListIsLeftOutOfTheFile() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setIcon(.tv, deviceUID: "lg", deviceName: nil)
        try store.setIcon(nil, deviceUID: "lg", deviceName: nil)
        #expect(store.deviceSettings.isEmpty)
        #expect(try !String(contentsOf: fileURL, encoding: .utf8).contains("deviceSettings"))
    }

    @Test func deviceSettingsSurviveOtherChanges() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setIcon(.tv, deviceUID: "lg", deviceName: "LG")
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "speakers"))
        try store.hide(HiddenDevice(deviceUID: "lg"))
        try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "earpods"))
        try store.setSettings(Settings(showVolumeHUD: false))

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.icon(forDeviceUID: "lg") == .tv)
        #expect(reloaded.rules.keys.sorted() == ["com.apple.Music"])
        #expect(reloaded.isHidden(deviceUID: "lg"))
    }

    /// A hand-edited file: an icon this version doesn't know loads (as the automatic icon) without losing the file,
    /// and is kept as written; a device listed twice: the first entry wins.
    @Test func handWrittenDeviceSettingsTolerateUnknownIconsAndDuplicates() throws {
        try write(#"{ "version": 1, "rules": [], "deviceSettings": [ { "deviceUID": "lg", "icon": "spaceship" }, { "deviceUID": "tv", "icon": "tv" }, { "deviceUID": "tv", "icon": "laptop" } ] }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.icon(forDeviceUID: "lg") == nil)
        #expect(store.icon(forDeviceUID: "tv") == .tv)
        #expect(store.deviceSettings == [DeviceSettings(deviceUID: "lg", icon: "spaceship"),
                                         DeviceSettings(deviceUID: "tv", icon: "tv")])
    }

    /// A name is trimmed and saved with macOS's name; it loads back, and its icon and its name change independently.
    @Test func deviceNamesLoadBackNextToTheIcon() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.customName(forDeviceUID: "modi") == nil)
        try store.setName("  Desk Headphones \n", deviceUID: "modi", deviceName: "Schiit Modi")
        try store.setIcon(.headphones, deviceUID: "modi", deviceName: "Schiit Modi")

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.customName(forDeviceUID: "modi") == "Desk Headphones")
        #expect(reloaded.deviceSettings == [DeviceSettings(deviceUID: "modi", deviceName: "Schiit Modi",
                                                           icon: "headphones", name: "Desk Headphones")])

        try reloaded.setIcon(nil, deviceUID: "modi", deviceName: "Schiit Modi")  // the name stays
        #expect(reloaded.deviceSettings == [DeviceSettings(deviceUID: "modi", deviceName: "Schiit Modi",
                                                           name: "Desk Headphones")])
    }

    /// Blank, nil or macOS's own name: back to macOS's name, which stays remembered.
    @Test func blankOrMacOSNameClearsTheName() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setName("Desk", deviceUID: "modi", deviceName: "Schiit Modi")
        try store.setName("   ", deviceUID: "modi", deviceName: "Schiit Modi")
        #expect(store.deviceSettings == [DeviceSettings(deviceUID: "modi", deviceName: "Schiit Modi")])

        try FileManager.default.removeItem(at: fileURL)
        try store.setName("Schiit Modi", deviceUID: "modi", deviceName: "Schiit Modi")  // nothing to save
        #expect(store.deviceSettings == [DeviceSettings(deviceUID: "modi", deviceName: "Schiit Modi")])
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))

        try store.setIcon(.tv, deviceUID: "lg", deviceName: "LG")
        try store.setName("Monitor", deviceUID: "lg", deviceName: nil)  // renamed while unplugged: "LG" stays
        try store.setName(nil, deviceUID: "lg", deviceName: nil)
        #expect(store.deviceSettings == [DeviceSettings(deviceUID: "modi", deviceName: "Schiit Modi"),
                                         DeviceSettings(deviceUID: "lg", deviceName: "LG", icon: "tv")])
    }

    /// Remembering names adds name-only entries at the end, in order; a device that already has an entry keeps its
    /// place, icon and own name, and gets macOS's new name if it changed. Blank names are skipped.
    @Test func rememberingNamesAddsNameOnlyEntries() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setName("Desk", deviceUID: "modi", deviceName: "Schiit Modi")
        try store.rememberNames([(deviceUID: "speakers", deviceName: "MacBook Pro Speakers"),
                                 (deviceUID: "modi", deviceName: "Modi 3+"),
                                 (deviceUID: "blank", deviceName: "  "),
                                 (deviceUID: "earpods", deviceName: "EarPods")])

        let reloaded = RulesStore(fileURL: fileURL)
        #expect(reloaded.deviceSettings == [
            DeviceSettings(deviceUID: "modi", deviceName: "Modi 3+", name: "Desk"),
            DeviceSettings(deviceUID: "speakers", deviceName: "MacBook Pro Speakers"),
            DeviceSettings(deviceUID: "earpods", deviceName: "EarPods"),
        ])
        #expect(reloaded.customName(forDeviceUID: "speakers") == nil, "remembered is not the user's name")
    }

    /// The same names again: no write (this runs on every reconcile).
    @Test func rememberingKnownNamesDoesNotWrite() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.rememberNames([(deviceUID: "earpods", deviceName: "EarPods")])
        try FileManager.default.removeItem(at: fileURL)

        try store.rememberNames([(deviceUID: "earpods", deviceName: "EarPods")])
        try store.rememberNames([])
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// The remembered name comes from device settings first, then from wherever else a device's name is kept.
    @Test func rememberedNameLooksEverywhereANameIsKept() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.rememberedName(forDeviceUID: "lg") == nil)

        try store.hide(HiddenDevice(deviceUID: "lg", deviceName: "LG ULTRAGEAR"))
        try store.hideInput(HiddenDevice(deviceUID: "zoom", deviceName: "ZoomAudioDevice"))
        try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: "earpods", deviceName: "EarPods"))
        #expect(store.rememberedName(forDeviceUID: "lg") == "LG ULTRAGEAR")
        #expect(store.rememberedName(forDeviceUID: "zoom") == "ZoomAudioDevice")
        #expect(store.rememberedName(forDeviceUID: "earpods") == "EarPods")

        try store.rememberNames([(deviceUID: "lg", deviceName: "LG Monitor")])
        #expect(store.rememberedName(forDeviceUID: "lg") == "LG Monitor", "device settings come first")
    }

    /// A hand-edited blank remembered name is no name: the next place is tried.
    @Test func handWrittenBlankRememberedNameIsSkipped() throws {
        try write(#"{ "version": 1, "rules": [], "deviceSettings": [ { "deviceUID": "lg", "deviceName": " " } ], "hiddenDevices": [ { "deviceUID": "lg", "deviceName": "LG" } ] }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.rememberedName(forDeviceUID: "lg") == "LG")
    }

    /// A hand-edited blank name is no name.
    @Test func handWrittenBlankNameIsMacOSName() throws {
        try write(#"{ "version": 1, "rules": [], "deviceSettings": [ { "deviceUID": "lg", "name": " " } ] }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.customName(forDeviceUID: "lg") == nil)
    }

    /// A misspelt SF Symbol name doesn't fail anywhere: the panel would just show nothing.
    @Test func everyDeviceIconIsARealSymbol() {
        for icon in DeviceIcon.allCases {
            #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon.symbol)")
        }
    }

    // MARK: Settings

    /// Defaults with no file, and the settings are always written (so they can be found and edited by hand).
    @Test func settingsDefaultToTheOverlayOnAndAreWritten() throws {
        let store = RulesStore(fileURL: fileURL)
        #expect(store.settings == Settings(showVolumeHUD: true, volumeHUDPosition: .topRight))
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))
        let saved = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(saved.contains(#""showVolumeHUD" : true"#))
        #expect(saved.contains(#""volumeHUDPosition" : "topRight""#))
    }

    @Test func settingsLoadBackAndSurviveOtherChanges() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setSettings(Settings(showVolumeHUD: false, volumeHUDPosition: .topMiddle))
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))
        try store.hide(HiddenDevice(deviceUID: "lg"))
        #expect(RulesStore(fileURL: fileURL).settings == Settings(showVolumeHUD: false, volumeHUDPosition: .topMiddle))
    }

    /// No `settings`, or an empty one: the overlay is on.
    @Test func missingSettingsLoadAsTheDefaults() throws {
        try write(#"{ "version": 1, "rules": [] }"#)
        #expect(RulesStore(fileURL: fileURL).settings.showVolumeHUD == true)
        try write(#"{ "version": 1, "rules": [], "settings": {} }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.settings == Settings())
    }

    /// A position this version doesn't know (hand-edited, or from a newer version) is top right; the rest still loads.
    @Test func unknownOverlayPositionLoadsAsTopRight() throws {
        try write(#"{ "version": 1, "rules": [], "settings": { "showVolumeHUD": false, "volumeHUDPosition": "bottomLeft" } }"#)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        #expect(store.settings == Settings(showVolumeHUD: false, volumeHUDPosition: .topRight))
    }

    /// MCP flags round-trip through the file; missing or partial `mcp` object loads as defaults (all off).
    @Test func mcpFlagsPersistAndLoadBack() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.setSettings(Settings(mcp: MCPSettings(enabled: true, observe: true)))

        let saved = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(saved.contains(#""mcp" : {"#))
        #expect(saved.contains(#""enabled" : true"#))
        #expect(saved.contains(#""observe" : true"#))

        #expect(RulesStore(fileURL: fileURL).settings.mcp == MCPSettings(enabled: true, observe: true))

        // Partial mcp object on disk: unknown fields missing are all false.
        try write(#"{ "version": 1, "rules": [], "settings": { "showVolumeHUD": true, "volumeHUDPosition": "topRight", "mcp": { "enabled": true } } }"#)
        #expect(RulesStore(fileURL: fileURL).settings.mcp == MCPSettings(enabled: true))

        // No `mcp` key at all: all defaults.
        try write(#"{ "version": 1, "rules": [], "settings": { "showVolumeHUD": true, "volumeHUDPosition": "topRight" } }"#)
        #expect(RulesStore(fileURL: fileURL).settings.mcp == MCPSettings())
    }

    /// `MCPSettings.read(from:)` — the CLI's standalone disk read when the App isn't running.
    @Test func mcpSettingsStandaloneRead() throws {
        // Missing file → defaults, no throw.
        let missing = fileURL.deletingLastPathComponent().appending(path: "absent.json")
        #expect(MCPSettings.read(from: missing) == MCPSettings())

        // Corrupt file → defaults (the CLI has nothing to do with a parse error here beyond "MCP disabled").
        try write("{ this is not json")
        #expect(MCPSettings.read(from: fileURL) == MCPSettings())

        // A real file written by the store round-trips.
        let store = RulesStore(fileURL: fileURL)
        try store.setSettings(Settings(mcp: MCPSettings(enabled: true, observe: true, route: true)))
        #expect(MCPSettings.read(from: fileURL) == MCPSettings(enabled: true, observe: true, route: true))
    }

    @Test func corruptFileIsMovedAsideAndWeStartEmpty() throws {
        try write("{ this is not json")
        let store = RulesStore(fileURL: fileURL)

        #expect(store.rules.isEmpty)
        #expect(store.loadError != nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(try String(contentsOf: SettingsFile(url: fileURL).corruptBackupURL, encoding: .utf8) == "{ this is not json")
    }

    /// The exact file, with everything in it: loading and saving it changes nothing. People edit this file and back it
    /// up, so its shape is a promise.
    @Test func aFullFileIsWrittenBackExactlyAsItWas() throws {
        let text = """
        {
          "activeAudioDevice" : {
            "deviceName" : "EarPods",
            "deviceUID" : "earpods"
          },
          "deviceSettings" : [
            {
              "deviceName" : "EarPods",
              "deviceUID" : "earpods",
              "icon" : "earbuds",
              "name" : "Desk"
            }
          ],
          "hiddenDevices" : [
            {
              "deviceName" : "LG ULTRAGEAR",
              "deviceUID" : "lg"
            }
          ],
          "hiddenInputs" : [
            {
              "deviceUID" : "zoom"
            }
          ],
          "rules" : [
            {
              "appName" : "Music",
              "bundleID" : "com.apple.Music",
              "deviceUID" : "earpods",
              "helperBundleIDs" : [

              ],
              "muted" : false,
              "volume" : 0.5
            },
            {
              "appName" : "Safari",
              "bundleID" : "com.apple.Safari",
              "followsSystemDefault" : true,
              "helperBundleIDs" : [

              ],
              "muted" : false,
              "volume" : 1
            }
          ],
          "settings" : {
            "mcp" : {
              "adjust" : false,
              "enabled" : true,
              "observe" : true,
              "route" : false
            },
            "showSystemPlayers" : false,
            "showVolumeHUD" : false,
            "volumeHUDPosition" : "topLeft"
          },
          "version" : 1
        }
        """
        try write(text)
        let store = RulesStore(fileURL: fileURL)
        #expect(store.loadError == nil)
        try store.save()
        #expect(try String(contentsOf: fileURL, encoding: .utf8) == text)
    }

    @Test func fileIsReadableJSONWithAVersion() throws {
        let store = RulesStore(fileURL: fileURL)
        try store.upsert(Rule(bundleID: "com.apple.Music", deviceUID: "earpods"))

        let text = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(text.contains("\"version\" : 1"))
        #expect(text.contains("\n"))  // pretty-printed, one field per line
    }
}
