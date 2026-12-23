/// The user's preferences for the helper itself, saved in settings.json as the top-level `settings` object. Every field
/// has a default, and a missing field (or a missing `settings`) loads as that default, so files from before a setting
/// existed keep their behaviour.
///
/// ```json
/// "settings" : { "showVolumeHUD" : true, "volumeHUDPosition" : "topRight" }
/// ```
struct Settings: Codable, Hashable, Sendable {
    /// Show Arlowe Audio Router's own volume overlay when it changes the active audio device with the volume keys. Off: no
    /// overlay at all for those keys (macOS shows none for keys Arlowe Audio Router takes).
    var showVolumeHUD = true
    /// Where on the screen that overlay shows.
    var volumeHUDPosition = VolumeHUDPosition.topRight

    init(showVolumeHUD: Bool = true, volumeHUDPosition: VolumeHUDPosition = .topRight) {
        self.showVolumeHUD = showVolumeHUD
        self.volumeHUDPosition = volumeHUDPosition
    }

    /// Missing fields take their default (synthesized Codable would refuse a file without them). So does a position
    /// this version doesn't know (a typo, or a newer version's): one bad setting mustn't lose the whole file's rules.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showVolumeHUD = try container.decodeIfPresent(Bool.self, forKey: .showVolumeHUD) ?? true
        volumeHUDPosition = (try? container.decodeIfPresent(VolumeHUDPosition.self, forKey: .volumeHUDPosition))
            .flatMap { $0 } ?? .topRight
    }
}

/// Where the volume overlay shows: along the top of the screen with the mouse, under the menu bar.
/// The raw values are what settings.json and the API use.
enum VolumeHUDPosition: String, Codable, CaseIterable, Sendable {
    case topLeft
    case topMiddle
    case topRight
}
