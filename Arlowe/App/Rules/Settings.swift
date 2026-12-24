/// The user's preferences for the helper itself, saved in settings.json as the top-level `settings` object. Every field
/// has a default, and a missing field (or a missing `settings`) loads as that default, so files from before a setting
/// existed keep their behaviour.
///
/// ```json
/// "settings" : {
///   "showVolumeHUD" : true,
///   "volumeHUDPosition" : "topRight",
///   "mcp" : { "enabled" : false, "observe" : false, "adjust" : false, "route" : false }
/// }
/// ```
struct Settings: Codable, Hashable, Sendable {
    /// Show Arlowe Audio Router's own volume overlay when it changes the active audio device with the volume keys. Off: no
    /// overlay at all for those keys (macOS shows none for keys Arlowe Audio Router takes).
    var showVolumeHUD = true
    /// Where on the screen that overlay shows.
    var volumeHUDPosition = VolumeHUDPosition.topRight
    /// MCP server opt-in flags (Phase 16). Nested so the CLI's `arlowe mcp serve` can disk-read just this sub-object
    /// without the full Settings grammar.
    var mcp = MCPSettings()

    init(showVolumeHUD: Bool = true,
         volumeHUDPosition: VolumeHUDPosition = .topRight,
         mcp: MCPSettings = MCPSettings()) {
        self.showVolumeHUD = showVolumeHUD
        self.volumeHUDPosition = volumeHUDPosition
        self.mcp = mcp
    }

    /// Missing fields take their default (synthesized Codable would refuse a file without them). So does a position
    /// this version doesn't know (a typo, or a newer version's): one bad setting mustn't lose the whole file's rules.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showVolumeHUD = try container.decodeIfPresent(Bool.self, forKey: .showVolumeHUD) ?? true
        volumeHUDPosition = (try? container.decodeIfPresent(VolumeHUDPosition.self, forKey: .volumeHUDPosition))
            .flatMap { $0 } ?? .topRight
        mcp = (try? container.decodeIfPresent(MCPSettings.self, forKey: .mcp)) ?? MCPSettings()
    }
}
