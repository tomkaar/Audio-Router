/// `mcp enable|disable|allow|deny`: the MCP tier flags, through `PUT /v1/settings` with only the field that
/// changes. Builds a `Plan` the way the volume-overlay settings commands do (CLI/Core/SettingsPlan.swift), so
/// tests can check what would be sent without a socket.
enum MCPSettingsPlan {
    static func enable(_ value: Bool, current: MCPSettings) -> Plan {
        guard value != current.enabled else {
            return Plan(requests: [], message: "MCP is already \(value ? "enabled" : "disabled").")
        }
        let body = API.PutSettings(mcp: API.PutMCPSettings(enabled: value))
        let msg = value
            ? "MCP enabled. Configure your client with `arlowe mcp config`, then `arlowe mcp allow observe|adjust|route` to grant the tiers you want."
            : "MCP disabled. Any running `arlowe mcp serve` session will exit cleanly."
        return Plan(requests: [PlannedRequest(action: .putSettings(body), label: "MCP enabled")],
                    message: msg)
    }

    static func allow(_ tier: MCPSettings.Tier, _ value: Bool, current: MCPSettings) -> Plan {
        let already = current.tiers[tier] == value
        guard !already else {
            return Plan(requests: [], message: "MCP tier '\(tier.rawValue)' is already \(value ? "allowed" : "denied").")
        }
        let body = putBody(tier: tier, value: value)
        let note = !current.enabled
            ? " MCP master is off — flip it on with `arlowe mcp enable` before launching a session."
            : ""
        let verb = value ? "allowed" : "denied"
        return Plan(requests: [PlannedRequest(action: .putSettings(body), label: "MCP tier \(tier.rawValue)")],
                    message: "MCP tier '\(tier.rawValue)' \(verb).\(note)")
    }

    private static func putBody(tier: MCPSettings.Tier, value: Bool) -> API.PutSettings {
        switch tier {
        case .observe: API.PutSettings(mcp: API.PutMCPSettings(observe: value))
        case .adjust: API.PutSettings(mcp: API.PutMCPSettings(adjust: value))
        case .route: API.PutSettings(mcp: API.PutMCPSettings(route: value))
        }
    }
}
