import Foundation

/// Per-device user settings saved in settings.json: hide, icon, custom name, and the remembered name of every
/// connected device the rules play on (so unplugged devices can still be named). All read through `deviceName(uid:)`,
/// which the panel, HUD and API use.
extension AppModel {
    /// Hides a device from the device lists (the panel, Raycast's pickers, the widgets), or shows it again. Saved.
    /// Any UID can be hidden, connected or not (hiding is harmless: it only takes a device out of lists); a connected
    /// device's name is remembered so it can be shown again by name while unplugged. Hiding one that's hidden, or
    /// showing one that isn't, changes nothing. For the API and the menu bar panel.
    public func setDeviceHidden(_ hidden: Bool, uid: String) throws {
        if hidden {
            try store.hide(HiddenDevice(deviceUID: uid, deviceName: devices.device(withUID: uid)?.systemName))
        } else {
            try store.unhide(deviceUID: uid)
        }
    }

    /// Picks the icon the panel shows for a device, or nil for its automatic one (from its transport). Saved in
    /// settings.json with the device's name, when it's connected, so the file says which device it is.
    public func setDeviceIcon(_ icon: DeviceIcon?, uid: String) throws {
        try store.setIcon(icon, deviceUID: uid, deviceName: devices.anyDevice(withUID: uid)?.systemName)
    }

    /// Gives a device Arlowe Audio Router's own name, or nil (or blank) for macOS's name again. Saved in settings.json next
    /// to its icon, with macOS's name when it's connected.
    public func setDeviceName(_ name: String?, uid: String) throws {
        try store.setName(name, deviceUID: uid, deviceName: devices.anyDevice(withUID: uid)?.systemName)
    }

    /// The name Arlowe Audio Router shows for a device, connected or not: the user's, else macOS's (connected), else
    /// `remembered` (what the caller knows, e.g. a volume reading), else the one settings.json remembers
    /// (`RulesStore.rememberedName`). nil if none is known: callers fall back to the UID.
    public func deviceName(uid: String, remembered: String? = nil) -> String? {
        store.customName(forDeviceUID: uid) ?? devices.anyDevice(withUID: uid)?.name ?? remembered
            ?? store.rememberedName(forDeviceUID: uid)
    }

    /// A volume reading under the name Arlowe Audio Router shows (it comes from CoreAudio with macOS's): for the volume
    /// overlay and the API's System Volume.
    public func named(_ volume: DeviceVolume) -> DeviceVolume {
        volume.named(deviceName(uid: volume.deviceUID, remembered: volume.deviceName) ?? volume.deviceName)
    }

    /// Remembers macOS's name for every connected device a rule plays on, now and after every change of the rules or
    /// the device list, so a rule to an unplugged device can still be named (settings.json `deviceSettings`, see
    /// `RulesStore.rememberNames`). Covers rules from anywhere (panel, API, a hand-edited file), rules saved before
    /// this existed (filled in at launch, for the devices that are connected), and a device macOS renames.
    ///
    /// The names are worked out inside the tracking and saved outside it, so the save (which changes
    /// `deviceSettings`) isn't itself a reason to run again. A slider drag changes `rules` many times a second; each
    /// run then finds the same names and doesn't write.
    func trackRuledDeviceNames() {
        guard isStarted else { return }
        let names = withObservationTracking {
            Self.ruledDeviceNames(rules: store.rules.values, devices: devices.systemDevices)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackRuledDeviceNames() }
        }
        do {
            try store.rememberNames(names)
        } catch {
            Log.rules.error("Couldn't remember device names: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// macOS's name (`systemName`, not the user's) of each connected device the rules play on, once per device, in a
    /// stable order (by app, then the rule's destinations in order): new entries land in the file in the same order
    /// every time. Devices that aren't connected are left out (their name isn't known now; a remembered one stays).
    nonisolated static func ruledDeviceNames(rules: some Collection<Rule>,
                                             devices: [AudioDevice]) -> [(deviceUID: String, deviceName: String)] {
        var seen: Set<String> = []
        return rules.sorted { $0.bundleID < $1.bundleID }
            .flatMap { $0.destinations.compactMap(\.output.deviceUID) }
            .filter { seen.insert($0).inserted }
            .compactMap { uid in devices.first { $0.uid == uid }.map { (deviceUID: uid, deviceName: $0.systemName) } }
    }
}
