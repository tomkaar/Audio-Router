/// The device the volume keys control instead of the system default output (phase 10). Saved in settings.json next to
/// the rules, as the top-level `activeAudioDevice`; absent means "the keys do what macOS does".
///
/// ```json
/// "activeAudioDevice" : { "deviceName" : "EarPods", "deviceUID" : "AppleUSBAudioEngine:…" }
/// ```
struct ActiveAudioDevice: Codable, Hashable, Sendable {
    /// The device's UID: what identifies it across replugs and reboots (the AudioObjectID does not).
    let deviceUID: String
    /// Remembered so Raycast and the menu can name the device while it's unplugged (like `Rule.appName`).
    var deviceName: String?
}
