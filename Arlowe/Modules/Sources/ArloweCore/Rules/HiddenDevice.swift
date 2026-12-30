/// An output device left out of the device pickers (Raycast's Route to ▸ and Active Audio Device, the widgets, the
/// menu): one you'll never use, such as a monitor's DisplayPort audio. Saved in settings.json next to the rules, as the
/// top-level `hiddenDevices` list; absent (or empty) means nothing is hidden.
///
/// ```json
/// "hiddenDevices" : [ { "deviceName" : "LG ULTRAGEAR", "deviceUID" : "1E6DD35B-…_0C80D020" } ]
/// ```
///
/// Hiding only takes a device out of the lists: a rule routed to it keeps playing there, and it stays the default
/// output if macOS makes it one.
///
/// Inputs are hidden separately (phase 12), in the top-level `hiddenInputs` list with the same entries: a device with
/// a mic and a speaker can have either side hidden, and hiding a virtual mic (Zoom, Teams) leaves its output alone.
public struct HiddenDevice: Codable, Hashable, Sendable {
    /// The device's UID: what identifies it across replugs and reboots.
    public let deviceUID: String
    /// Remembered so a hidden device can be named (and shown again) while it's unplugged.
    public var deviceName: String?

    public init(deviceUID: String, deviceName: String? = nil) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
    }
}
