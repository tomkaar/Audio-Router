import ArloweContracts
import Observation

/// The rules and everything else the user has set: the one place it's read and changed. Kept between launches by a
/// `SettingsStorage` (settings.json, see `SettingsFile`).
///
/// Guarantees:
/// - **Save first, then publish**: if saving fails, the method throws and nothing here changes.
/// - **Everything together**: each save writes all of it, so saving a rule can never drop the hidden devices, or the
///   other way round.
/// - If what's saved can't be loaded, we start empty, with `loadError` set.
///
/// The app, the panel and the server can only read it. Changes go through `AppModel`'s actions, which check them and apply
/// them at once: that's why nothing here that changes something is `public`.
@MainActor
@Observable
public final class RulesStore {
    /// Keyed by app bundle ID: at most one rule per app.
    public private(set) var rules: [String: Rule] = [:]
    /// The device the volume keys control instead of the default output; nil = the keys do what macOS does.
    public private(set) var activeAudioDevice: ActiveAudioDevice?
    /// Output devices left out of the device pickers, in the order they were hidden.
    public private(set) var hiddenDevices: [HiddenDevice] = []
    /// Input devices left out of the input lists, in the order they were hidden. Separate from `hiddenDevices`.
    public private(set) var hiddenInputs: [HiddenDevice] = []
    /// Icons and names the user picked for devices, and macOS's names remembered for them, in the order the devices
    /// were first added.
    public private(set) var deviceSettings: [DeviceSettings] = []
    /// The user's preferences for the helper (see `Settings`).
    public private(set) var settings = Settings()
    /// Why the last load failed, if it did (shown in the menu).
    public private(set) var loadError: String?

    @ObservationIgnored private let storage: any SettingsStorage

    public init(storage: any SettingsStorage) {
        self.storage = storage
        do {
            publish(try storage.load())
        } catch {
            loadError = error.message
            Log.rules.error("\(error.message, privacy: .public)")
        }
        if let device = activeAudioDevice {
            Log.rules.info("Active audio device: \(device.deviceUID, privacy: .public)")
        }
    }

    // MARK: - Changes

    /// Adds or replaces the rule for `rule.bundleID`.
    func upsert(_ rule: Rule) throws {
        try commit { $0.rules[rule.bundleID] = rule }
        Log.rules.info("Rule saved: \(rule.bundleID, privacy: .public) → \(rule.output.description, privacy: .public), volume \(Int((rule.volume * 100).rounded()))%\(rule.muted ? ", muted" : "")")
    }

    /// Replaces a rule in memory only, without saving it: for a slider being dragged, which changes a level
    /// many times a second. Observers see it at once (the Router plays the new level, the event stream sends it).
    /// `save()` saves it when the drag ends; so does any other change in the meantime (each save covers
    /// everything). Quitting mid-drag loses only that drag.
    func preview(_ rule: Rule) {
        rules[rule.bundleID] = rule
    }

    /// Saves everything as it is in memory: after `preview`.
    func save() throws {
        try commit()
        Log.rules.info("Rules saved")
    }

    /// Removes the rule for `bundleID`. Removing a rule that doesn't exist is not an error.
    func remove(bundleID: String) throws {
        guard rules[bundleID] != nil else { return }
        try commit { $0.rules[bundleID] = nil }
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
        try commit { $0.activeAudioDevice = device }
        if let device {
            Log.rules.info("Active audio device: \(device.deviceUID, privacy: .public)")
        } else {
            Log.rules.info("Active audio device cleared")
        }
    }

    public func isHidden(deviceUID: String) -> Bool {
        hiddenDevices.contains { $0.deviceUID == deviceUID }
    }

    /// Hides a device, or updates the name it's remembered by. Hiding it again under the same name doesn't write.
    func hide(_ device: HiddenDevice) throws {
        guard let updated = Self.hiding(device, in: hiddenDevices) else { return }
        try commit { $0.hiddenDevices = updated }
        Log.rules.info("Device hidden: \(device.deviceUID, privacy: .public)")
    }

    /// Shows a device again. Showing one that isn't hidden is not an error and doesn't write.
    func unhide(deviceUID: String) throws {
        guard isHidden(deviceUID: deviceUID) else { return }
        try commit { $0.hiddenDevices.removeAll { $0.deviceUID == deviceUID } }
        Log.rules.info("Device shown again: \(deviceUID, privacy: .public)")
    }

    public func isInputHidden(deviceUID: String) -> Bool {
        hiddenInputs.contains { $0.deviceUID == deviceUID }
    }

    /// Hides an input (its output side, if it has one, stays as it is). As `hide`.
    func hideInput(_ device: HiddenDevice) throws {
        guard let updated = Self.hiding(device, in: hiddenInputs) else { return }
        try commit { $0.hiddenInputs = updated }
        Log.rules.info("Input hidden: \(device.deviceUID, privacy: .public)")
    }

    /// Shows an input again. As `unhide`.
    func unhideInput(deviceUID: String) throws {
        guard isInputHidden(deviceUID: deviceUID) else { return }
        try commit { $0.hiddenInputs.removeAll { $0.deviceUID == deviceUID } }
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
    public func icon(forDeviceUID uid: String) -> DeviceIcon? {
        deviceSettings.first { $0.deviceUID == uid }?.icon.flatMap(DeviceIcon.init(rawValue:))
    }

    /// The name the user gave a device; nil = macOS's name.
    public func customName(forDeviceUID uid: String) -> String? {
        deviceSettings.first { $0.deviceUID == uid }?.customName
    }

    /// macOS's name for a device, as last seen: from its `deviceSettings` entry, else from where it's hidden or the
    /// Active Audio Device. For naming a device while it's unplugged; nil if it was never remembered (callers fall back
    /// to the UID). Not the user's own name: that's `customName`.
    public func rememberedName(forDeviceUID uid: String) -> String? {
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
        try commit { $0.deviceSettings = updated }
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
        try commit { $0.deviceSettings = updated }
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
        try commit { $0.settings = updated }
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

    // MARK: - Saving

    /// Everything held here, as one value.
    private var state: SavedState {
        SavedState(rules: rules, activeAudioDevice: activeAudioDevice, hiddenDevices: hiddenDevices,
                   hiddenInputs: hiddenInputs, deviceSettings: deviceSettings, settings: settings)
    }

    /// Makes a change, saves everything, then publishes it. Throws without publishing if saving fails. Every change
    /// goes through here.
    private func commit(_ change: (inout SavedState) -> Void = { _ in }) throws {
        var updated = state
        change(&updated)
        try storage.save(updated)
        publish(updated)
    }

    /// Assigns only what changed: each assignment to an observed property notifies (a reconcile, an SSE event).
    private func publish(_ new: SavedState) {
        if new.rules != rules { rules = new.rules }
        if new.activeAudioDevice != activeAudioDevice { activeAudioDevice = new.activeAudioDevice }
        if new.hiddenDevices != hiddenDevices { hiddenDevices = new.hiddenDevices }
        if new.hiddenInputs != hiddenInputs { hiddenInputs = new.hiddenInputs }
        if new.deviceSettings != deviceSettings { deviceSettings = new.deviceSettings }
        if new.settings != settings { settings = new.settings }
    }
}
