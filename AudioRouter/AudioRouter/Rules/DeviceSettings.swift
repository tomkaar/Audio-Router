/// What the user changed about one output device: its icon in the panel, and its name everywhere AudioRouter shows it.
/// Saved in settings.json as the top-level `deviceSettings` list, one entry per device; absent (or empty) means every
/// device has its automatic icon and macOS's name.
///
/// ```json
/// "deviceSettings" : [
///   { "deviceName" : "Schiit Modi", "deviceUID" : "AppleUSBAudioEngine:…", "icon" : "headphones", "name" : "Desk Headphones" }
/// ]
/// ```
///
/// macOS doesn't let apps rename most output devices (the name comes from the driver), so the name is AudioRouter's own.
///
/// `icon` stays a plain string, not a `DeviceIcon`: a value this version doesn't know (a typo, or a newer version's
/// icon) then can't make the whole file unreadable. It shows as the automatic icon, and stays in the file untouched.
struct DeviceSettings: Codable, Hashable, Sendable {
    /// The device's UID: what identifies it across replugs and reboots.
    let deviceUID: String
    /// macOS's name for the device, remembered so the file says which device this is, also while it's unplugged.
    var deviceName: String?
    /// A `DeviceIcon` raw value; nil = the automatic icon.
    var icon: String?
    /// The name the user gave it; nil = macOS's name.
    var name: String?

    init(deviceUID: String, deviceName: String? = nil, icon: String? = nil, name: String? = nil) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.icon = icon
        self.name = name
    }

    /// Nothing changed from the automatic icon and macOS's name: the entry can go.
    var isEmpty: Bool { icon == nil && name == nil }

    /// The user's name, trimmed; nil if there's none or it's blank (a hand-edited `"name" : ""`).
    var customName: String? { Self.cleanName(name) }

    /// Trims a typed name; blank is no name.
    static func cleanName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
