import ArloweContracts
import Foundation
import Observation

/// The saved rules, backed by `~/Library/Application Support/Arlowe/settings.json`.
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
/// `activeAudioDevice` (phase 10), `hiddenDevices`, `hiddenInputs` and `deviceSettings` are optional and left out when not set (or empty), so files from
/// before them load unchanged and the version stays 1. `settings` is always written (so it can be found and edited by
/// hand), and a missing one loads as the defaults.
///
/// Guarantees:
/// - **Atomic writes**: `.atomic` writes to a temporary file and renames it over the old one, so a crash mid-write
///   leaves either the old or the new file, never half of one.
/// - **Save first, then publish**: if writing fails, the method throws and `rules` stays as it is on disk.
/// - **Tolerant load**: a missing file means "no rules yet". A file that can't be decoded is moved aside to
///   `settings.corrupt.json` (so the next save can't destroy it) and we start empty, with `loadError` set.
@MainActor
@Observable
final class RulesStore {
    /// Keyed by app bundle ID: at most one rule per app.
    private(set) var rules: [String: Rule] = [:]
    /// The device the volume keys control instead of the default output; nil = the keys do what macOS does.
    private(set) var activeAudioDevice: ActiveAudioDevice?
    /// Output devices left out of the device pickers, in the order they were hidden.
    private(set) var hiddenDevices: [HiddenDevice] = []
    /// Input devices left out of the input lists, in the order they were hidden. Separate from `hiddenDevices`.
    private(set) var hiddenInputs: [HiddenDevice] = []
    /// Icons and names the user picked for devices, and macOS's names remembered for them, in the order the devices
    /// were first added.
    private(set) var deviceSettings: [DeviceSettings] = []
    /// The user's preferences for the helper (see `Settings`).
    private(set) var settings = Settings()
    /// Why the last load failed, if it did (shown in the menu).
    private(set) var loadError: String?

    let fileURL: URL

    static let currentVersion = 1

    /// `~/Library/Application Support/Arlowe/settings.json`.
    static var defaultFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Arlowe", directoryHint: .isDirectory)
            .appending(path: "settings.json")
    }

    init(fileURL: URL = RulesStore.defaultFileURL) {
        self.fileURL = fileURL
        load()
    }

    var corruptBackupURL: URL {
        fileURL.deletingLastPathComponent().appending(path: "settings.corrupt.json")
    }

    // MARK: - Changes

    /// Adds or replaces the rule for `rule.bundleID`.
    func upsert(_ rule: Rule) throws {
        var updated = rules
        updated[rule.bundleID] = rule
        try commit(rules: updated)
        Log.rules.info("Rule saved: \(rule.bundleID, privacy: .public) → \(rule.output.description, privacy: .public), volume \(Int((rule.volume * 100).rounded()))%\(rule.muted ? ", muted" : "")")
    }

    /// Replaces a rule in memory only, without writing settings.json: for a slider being dragged, which changes a level
    /// many times a second. Observers see it at once (the Router plays the new level, the event stream sends it).
    /// `save()` writes it when the drag ends; so does any other change in the meantime (the file always holds
    /// everything). Quitting mid-drag loses only that drag.
    func preview(_ rule: Rule) {
        rules[rule.bundleID] = rule
    }

    /// Writes settings.json as it is in memory: after `preview`.
    func save() throws {
        try commit()
        Log.rules.info("Rules saved")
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

    func isHidden(deviceUID: String) -> Bool {
        hiddenDevices.contains { $0.deviceUID == deviceUID }
    }

    /// Hides a device, or updates the name it's remembered by. Hiding it again under the same name doesn't write.
    func hide(_ device: HiddenDevice) throws {
        guard let updated = Self.hiding(device, in: hiddenDevices) else { return }
        try commit(hiddenDevices: updated)
        Log.rules.info("Device hidden: \(device.deviceUID, privacy: .public)")
    }

    /// Shows a device again. Showing one that isn't hidden is not an error and doesn't write.
    func unhide(deviceUID: String) throws {
        guard isHidden(deviceUID: deviceUID) else { return }
        try commit(hiddenDevices: hiddenDevices.filter { $0.deviceUID != deviceUID })
        Log.rules.info("Device shown again: \(deviceUID, privacy: .public)")
    }

    func isInputHidden(deviceUID: String) -> Bool {
        hiddenInputs.contains { $0.deviceUID == deviceUID }
    }

    /// Hides an input (its output side, if it has one, stays as it is). As `hide`.
    func hideInput(_ device: HiddenDevice) throws {
        guard let updated = Self.hiding(device, in: hiddenInputs) else { return }
        try commit(hiddenInputs: updated)
        Log.rules.info("Input hidden: \(device.deviceUID, privacy: .public)")
    }

    /// Shows an input again. As `unhide`.
    func unhideInput(deviceUID: String) throws {
        guard isInputHidden(deviceUID: deviceUID) else { return }
        try commit(hiddenInputs: hiddenInputs.filter { $0.deviceUID != deviceUID })
        Log.rules.info("Input shown again: \(deviceUID, privacy: .public)")
    }

    /// `list` with the device hidden: added at the end, or its remembered name updated in place (a nil name keeps the
    /// known one, e.g. hidden again while unplugged). nil if nothing changes.
    private static func hiding(_ device: HiddenDevice, in list: [HiddenDevice]) -> [HiddenDevice]? {
        var updated = list
        if let index = updated.firstIndex(where: { $0.deviceUID == device.deviceUID }) {
            let named = HiddenDevice(deviceUID: device.deviceUID, deviceName: device.deviceName ?? updated[index].deviceName)
            guard named != updated[index] else { return nil }
            updated[index] = named
        } else {
            updated.append(device)
        }
        return updated
    }

    /// The icon picked for a device; nil = its automatic one (none picked, or one this version doesn't know).
    func icon(forDeviceUID uid: String) -> DeviceIcon? {
        deviceSettings.first { $0.deviceUID == uid }?.icon.flatMap(DeviceIcon.init(rawValue:))
    }

    /// The name the user gave a device; nil = macOS's name.
    func customName(forDeviceUID uid: String) -> String? {
        deviceSettings.first { $0.deviceUID == uid }?.customName
    }

    /// macOS's name for a device, as last seen: from its `deviceSettings` entry, else from where it's hidden or the
    /// Active Audio Device. For naming a device while it's unplugged; nil if it was never remembered (callers fall back
    /// to the UID). Not the user's own name: that's `customName`.
    func rememberedName(forDeviceUID uid: String) -> String? {
        let candidates = [deviceSettings.first { $0.deviceUID == uid }?.deviceName,
                          hiddenDevices.first { $0.deviceUID == uid }?.deviceName,
                          hiddenInputs.first { $0.deviceUID == uid }?.deviceName,
                          activeAudioDevice?.deviceUID == uid ? activeAudioDevice?.deviceName : nil]
        return candidates.lazy.compactMap { DeviceSettings.cleanName($0) }.first
    }

    /// Remembers macOS's names for devices (connected ones: the caller knows their names), so they can be named while
    /// unplugged. A device that has no entry gets one holding only its name; one whose name changed in macOS gets the
    /// new one. All in one write, and none if nothing changed.
    func rememberNames(_ names: [(deviceUID: String, deviceName: String)]) throws {
        var updated = deviceSettings
        var remembered: [String] = []
        for (uid, name) in names {
            guard let name = DeviceSettings.cleanName(name),
                  let changed = Self.changing(updated, deviceUID: uid, deviceName: name, { _ in }) else { continue }
            updated = changed
            remembered.append("\(uid) → \(name)")
        }
        guard !remembered.isEmpty else { return }
        try commit(deviceSettings: updated)
        Log.rules.info("Device names remembered: \(remembered.joined(separator: ", "), privacy: .public)")
    }

    /// Picks a device's icon, or goes back to the automatic one with nil. Nothing changed: no write.
    func setIcon(_ icon: DeviceIcon?, deviceUID: String, deviceName: String?) throws {
        guard try changeDeviceSettings(deviceUID: deviceUID, deviceName: deviceName, { $0.icon = icon?.rawValue })
        else { return }
        Log.rules.info("Device icon: \(deviceUID, privacy: .public) → \(icon?.rawValue ?? "automatic", privacy: .public)")
    }

    /// Names a device, or goes back to macOS's name with nil. The name is trimmed; a blank one, or macOS's own name,
    /// is no name (the entry then holds only the icon, or goes). Nothing changed: no write.
    func setName(_ name: String?, deviceUID: String, deviceName: String?) throws {
        var cleaned = DeviceSettings.cleanName(name)
        let changed = try changeDeviceSettings(deviceUID: deviceUID, deviceName: deviceName) { entry in
            if cleaned == entry.deviceName { cleaned = nil }
            entry.name = cleaned
        }
        guard changed else { return }
        Log.rules.info("Device name: \(deviceUID, privacy: .public) → \(cleaned ?? "macOS name", privacy: .public)")
    }

    /// One device's entry, changed and saved (see `changing`).
    /// - Returns: false if nothing changed (and nothing was written).
    private func changeDeviceSettings(deviceUID: String, deviceName: String?,
                                      _ change: (inout DeviceSettings) -> Void) throws -> Bool {
        guard let updated = Self.changing(deviceSettings, deviceUID: deviceUID, deviceName: deviceName, change) else {
            return false
        }
        try commit(deviceSettings: updated)
        return true
    }

    /// `list` with one device's entry found or made, changed, then dropped if nothing is left in it. A device keeps
    /// its place in the list; a nil `deviceName` keeps the known one (changed while unplugged). nil if nothing changes.
    private static func changing(_ list: [DeviceSettings], deviceUID: String, deviceName: String?,
                                 _ change: (inout DeviceSettings) -> Void) -> [DeviceSettings]? {
        var updated = list
        let index = updated.firstIndex { $0.deviceUID == deviceUID }
        var entry = index.map { updated[$0] } ?? DeviceSettings(deviceUID: deviceUID)
        entry.deviceName = deviceName ?? entry.deviceName
        change(&entry)
        switch (index, entry.isEmpty) {
        case (nil, true): return nil  // nothing to forget
        case (nil, false): updated.append(entry)
        case (let index?, true): updated.remove(at: index)
        case (let index?, false):
            guard entry != updated[index] else { return nil }
            updated[index] = entry
        }
        return updated
    }

    /// Saves new settings. The same settings again don't write.
    func setSettings(_ updated: Settings) throws {
        guard updated != settings else { return }
        try commit(settings: updated)
        let summary = mcpSummary(updated.mcp)
        Log.rules.info("Settings saved: volume overlay \(updated.showVolumeHUD ? "on" : "off", privacy: .public), \(updated.volumeHUDPosition.rawValue, privacy: .public), MCP \(summary, privacy: .public), system players \(updated.showSystemPlayers ? "on" : "off", privacy: .public)")
    }

    /// One-line summary of the MCP flags for the "Settings saved" log line: `"off"`, `"on (no tiers)"`,
    /// or `"on (observe, adjust)"`.
    private func mcpSummary(_ mcp: MCPSettings) -> String {
        guard mcp.enabled else { return "off" }
        var tiers: [String] = []
        if mcp.observe { tiers.append("observe") }
        if mcp.adjust  { tiers.append("adjust") }
        if mcp.route   { tiers.append("route") }
        return "on (\(tiers.isEmpty ? "no tiers" : tiers.joined(separator: ", ")))"
    }

    // MARK: - Persistence

    private struct FileContents: Codable {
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
    }

    /// Writes the whole file, then publishes it. Throws without publishing if the write fails.
    ///
    /// Every change goes through here and the file always holds *everything*: each parameter defaults to the current
    /// value, so saving a rule can never drop the active device, the hidden devices or the device settings, and the
    /// other way round.
    /// `activeAudioDevice` is a double optional: `nil` = keep the current one, `.some(nil)` = clear it.
    private func commit(rules updatedRules: [String: Rule]? = nil,
                        activeAudioDevice updatedDevice: ActiveAudioDevice?? = nil,
                        hiddenDevices updatedHidden: [HiddenDevice]? = nil,
                        hiddenInputs updatedHiddenInputs: [HiddenDevice]? = nil,
                        deviceSettings updatedDeviceSettings: [DeviceSettings]? = nil,
                        settings updatedSettings: Settings? = nil) throws {
        let newRules = updatedRules ?? rules
        let newDevice = updatedDevice ?? activeAudioDevice
        let newHidden = updatedHidden ?? hiddenDevices
        let newHiddenInputs = updatedHiddenInputs ?? hiddenInputs
        let newDeviceSettings = updatedDeviceSettings ?? deviceSettings
        let newSettings = updatedSettings ?? settings
        let contents = FileContents(
            version: Self.currentVersion,
            rules: newRules.values.sorted { $0.bundleID < $1.bundleID },
            activeAudioDevice: newDevice,
            hiddenDevices: newHidden.isEmpty ? nil : newHidden,
            hiddenInputs: newHiddenInputs.isEmpty ? nil : newHiddenInputs,
            deviceSettings: newDeviceSettings.isEmpty ? nil : newDeviceSettings,
            settings: newSettings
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
        if updatedHidden != nil { hiddenDevices = newHidden }
        if updatedHiddenInputs != nil { hiddenInputs = newHiddenInputs }
        if updatedDeviceSettings != nil { deviceSettings = newDeviceSettings }
        if updatedSettings != nil { settings = newSettings }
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
                Log.rules.error("settings.json is version \(contents.version), newer than \(Self.currentVersion); loading anyway")
            }
            // If a hand-edited file lists an app twice, the last entry wins.
            rules = Dictionary(contents.rules.map { ($0.bundleID, $0) }, uniquingKeysWith: { _, last in last })
            activeAudioDevice = contents.activeAudioDevice
            // A hand-edited file may list a device twice: the first entry wins, keeping the order.
            var seen = Set<String>()
            hiddenDevices = (contents.hiddenDevices ?? []).filter { seen.insert($0.deviceUID).inserted }
            seen = []
            hiddenInputs = (contents.hiddenInputs ?? []).filter { seen.insert($0.deviceUID).inserted }
            seen = []
            deviceSettings = (contents.deviceSettings ?? []).filter { seen.insert($0.deviceUID).inserted }
            settings = contents.settings ?? Settings()
            loadError = nil
            Log.rules.info("Loaded \(self.rules.count) rule(s) from \(self.fileURL.path, privacy: .public)")
            if let device = activeAudioDevice {
                Log.rules.info("Active audio device: \(device.deviceUID, privacy: .public)")
            }
        } catch {
            fail("settings.json is not valid (\(error.localizedDescription)); moved to settings.corrupt.json", moveAside: true)
        }
    }

    private func fail(_ message: String, moveAside: Bool) {
        rules = [:]
        activeAudioDevice = nil
        hiddenDevices = []
        hiddenInputs = []
        deviceSettings = []
        settings = Settings()
        loadError = message
        Log.rules.error("\(message, privacy: .public)")
        guard moveAside else { return }
        try? FileManager.default.removeItem(at: corruptBackupURL)
        try? FileManager.default.moveItem(at: fileURL, to: corruptBackupURL)
    }
}
