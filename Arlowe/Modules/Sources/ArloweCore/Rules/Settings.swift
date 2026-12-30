import ArloweContracts

/// The user's preferences for the helper itself, saved in settings.json as the top-level `settings` object. Every field
/// has a default, and a missing field (or a missing `settings`) loads as that default, so files from before a setting
/// existed keep their behaviour.
///
/// ```json
/// "settings" : {
///   "showVolumeHUD" : true,
///   "volumeHUDPosition" : "topRight",
///   "mcp" : { "enabled" : false, "observe" : false, "adjust" : false, "route" : false },
///   "showSystemPlayers" : false
/// }
/// ```
public struct Settings: Codable, Hashable, Sendable {
    /// Show Arlowe Audio Router's own volume overlay when it changes the active audio device with the volume keys. Off: no
    /// overlay at all for those keys (macOS shows none for keys Arlowe Audio Router takes).
    public var showVolumeHUD = true
    /// Where on the screen that overlay shows.
    public var volumeHUDPosition = VolumeHUDPosition.topRight
    /// MCP server opt-in flags (Phase 16). Nested so the CLI's `arlowe mcp serve` can disk-read just this sub-object
    /// without the full Settings grammar.
    public var mcp = MCPSettings()
    /// Show what other apps play too, read from macOS's own Now Playing (`SystemPlayers`). Off until the user agrees
    /// in the panel: it relies on something Apple doesn't support. For the same reason the socket API doesn't have it.
    public var showSystemPlayers = false

    public init(showVolumeHUD: Bool = true,
         volumeHUDPosition: VolumeHUDPosition = .topRight,
         mcp: MCPSettings = MCPSettings(),
         showSystemPlayers: Bool = false) {
        self.showVolumeHUD = showVolumeHUD
        self.volumeHUDPosition = volumeHUDPosition
        self.mcp = mcp
        self.showSystemPlayers = showSystemPlayers
    }

    /// Missing fields take their default (synthesized Codable would refuse a file without them). So does a position
    /// this version doesn't know (a typo, or a newer version's): one bad setting mustn't lose the whole file's rules.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showVolumeHUD = try container.decodeIfPresent(Bool.self, forKey: .showVolumeHUD) ?? true
        volumeHUDPosition = (try? container.decodeIfPresent(VolumeHUDPosition.self, forKey: .volumeHUDPosition))
            .flatMap { $0 } ?? .topRight
        mcp = (try? container.decodeIfPresent(MCPSettings.self, forKey: .mcp)) ?? MCPSettings()
        showSystemPlayers = (try? container.decodeIfPresent(Bool.self, forKey: .showSystemPlayers)) ?? false
    }
}
