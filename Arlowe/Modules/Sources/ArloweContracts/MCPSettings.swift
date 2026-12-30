import Foundation

/// The four MCP permission flags, saved as the `mcp` sub-object of `settings` in settings.json:
///
/// ```json
/// "settings" : {
///   "mcp" : { "enabled" : false, "observe" : false, "adjust" : false, "route" : false }
/// }
/// ```
///
/// All default off, so `arlowe mcp serve` is deliberately useless until the user turns something on (the panel's
/// Enable toggle, or `arlowe mcp enable` + `arlowe mcp allow <tier>`). Lives in ArloweContracts so both the App (the writer)
/// and the CLI's `mcp serve` (the reader, which may run while the App is down) see the same shape.
public struct MCPSettings: Codable, Hashable, Sendable {
    /// The master switch. `arlowe mcp serve` exits non-zero when this is false.
    public var enabled: Bool = false
    /// Read-only tools: `get_audio_state`, `list_applications`, `list_audio_devices`, `get_application`.
    public var observe: Bool = false
    /// Level tools: `set_application_volume`, `set_application_mute`, `set_system_volume`, `set_device_volume`.
    public var adjust: Bool = false
    /// Routing tools: `set_application_output`, `clear_application_output`, `set_default_output`.
    public var route: Bool = false

    public init(enabled: Bool = false, observe: Bool = false, adjust: Bool = false, route: Bool = false) {
        self.enabled = enabled
        self.observe = observe
        self.adjust = adjust
        self.route = route
    }

    /// Missing fields take their default (synthesized Codable would refuse a file without them). Matches the lenient
    /// decode in `Settings`: one typo mustn't lose the whole file's rules.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        observe = try container.decodeIfPresent(Bool.self, forKey: .observe) ?? false
        adjust = try container.decodeIfPresent(Bool.self, forKey: .adjust) ?? false
        route = try container.decodeIfPresent(Bool.self, forKey: .route) ?? false
    }
}

extension MCPSettings {
    /// The three sub-tier flags as a map for the `get_permissions` tool, and for callers that want to iterate.
    public var tiers: [Tier: Bool] {
        [.observe: observe, .adjust: adjust, .route: route]
    }

    /// Whether this settings snapshot grants the given tier. Ignores `enabled` — matching
    /// `advertisedNames(for:)`'s current behaviour, where `get_permissions` is advertised even when the
    /// master is off and per-tier tools are gated only by their own flag. The tier guard (not this method)
    /// is what refuses calls when the master is off.
    public func allows(_ tier: Tier) -> Bool { tiers[tier] ?? false }

    public enum Tier: String, CaseIterable, Sendable {
        case observe, adjust, route
    }

    /// Reads just the `mcp` sub-object from a settings.json file on disk, for the CLI's standalone read when the App
    /// isn't running. A missing file, a missing `settings`, a missing `mcp`, a corrupted file or any decode failure
    /// all give the all-false defaults: `arlowe mcp serve` then refuses to start the same way it would with master
    /// explicitly off. Never throws; the CLI has nothing useful to do with a parse error here beyond "MCP disabled".
    public static func read(from fileURL: URL) -> MCPSettings {
        guard let data = try? Data(contentsOf: fileURL) else { return MCPSettings() }
        struct FileWithMCP: Decodable {
            struct SettingsWithMCP: Decodable { var mcp: MCPSettings? }
            var settings: SettingsWithMCP?
        }
        guard let file = try? JSONDecoder().decode(FileWithMCP.self, from: data) else { return MCPSettings() }
        return file.settings?.mcp ?? MCPSettings()
    }
}
