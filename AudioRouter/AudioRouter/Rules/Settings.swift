/// The user's preferences for the helper itself, saved in rules.json as the top-level `settings` object. Every field
/// has a default, and a missing field (or a missing `settings`) loads as that default, so files from before a setting
/// existed keep their behaviour.
///
/// ```json
/// "settings" : { "showVolumeHUD" : true }
/// ```
struct Settings: Codable, Hashable, Sendable {
    /// Show AudioRouter's own volume overlay (top right) when it changes the active audio device with the volume
    /// keys. Off: no overlay at all for those keys (macOS shows none for keys AudioRouter takes).
    var showVolumeHUD = true

    init(showVolumeHUD: Bool = true) {
        self.showVolumeHUD = showVolumeHUD
    }

    /// Missing fields take their default (synthesized Codable would refuse a file without them).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showVolumeHUD = try container.decodeIfPresent(Bool.self, forKey: .showVolumeHUD) ?? true
    }
}
