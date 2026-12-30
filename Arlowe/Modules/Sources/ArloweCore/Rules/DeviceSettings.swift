/// What Arlowe Audio Router knows about one device beyond what macOS tells it right now: the icon picked for the panel, the name
/// the user gave it, and macOS's name, remembered so the device can be named while it's unplugged. Saved in
/// settings.json as the top-level `deviceSettings` list, one entry per device; absent (or empty) means no device has
/// been picked an icon, renamed, or remembered.
///
/// An entry can hold only `deviceName`: a device a rule plays on is remembered that way (`RulesStore.rememberNames`),
/// so a rule to an unplugged device still shows its name instead of its UID. Such an entry stays after the rule goes:
/// it's small, and the name stays useful.
///
/// ```json
/// "deviceSettings" : [
///   { "deviceName" : "Schiit Modi", "deviceUID" : "AppleUSBAudioEngine:…", "icon" : "headphones", "name" : "Desk Headphones" }
/// ]
/// ```
///
/// macOS doesn't let apps rename most output devices (the name comes from the driver), so the name is Arlowe Audio Router's own.
///
/// `icon` stays a plain string, not a `DeviceIcon`: a value this version doesn't know (a typo, or a newer version's
/// icon) then can't make the whole file unreadable. It shows as the automatic icon, and stays in the file untouched.
public struct DeviceSettings: Codable, Hashable, Sendable {
    /// The device's UID: what identifies it across replugs and reboots.
    public let deviceUID: String
    /// macOS's name for the device, remembered so the file says which device this is, also while it's unplugged.
    public var deviceName: String?
    /// A `DeviceIcon` raw value; nil = the automatic icon.
    public var icon: String?
    /// The name the user gave it; nil = macOS's name.
    public var name: String?

    public init(deviceUID: String, deviceName: String? = nil, icon: String? = nil, name: String? = nil) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.icon = icon
        self.name = name
    }

    /// Nothing to keep: no icon, no name of the user's, and no macOS name remembered. The entry can go.
    public var isEmpty: Bool { icon == nil && name == nil && deviceName == nil }

    /// The user's name, trimmed; nil if there's none or it's blank (a hand-edited `"name" : ""`).
    public var customName: String? { Self.cleanName(name) }

    /// Trims a typed name; blank is no name.
    static func cleanName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
