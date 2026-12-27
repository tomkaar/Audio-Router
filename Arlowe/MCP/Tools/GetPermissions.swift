import Foundation
import MCP

/// `get_permissions`: the always-on MCP tool (Phase 16.6). Tells the model what Arlowe will let it do before it tries
/// something the user hasn't allowed yet, and names the setting the user has to flip to grant it.
///
/// This tool is registered whenever `arlowe mcp serve` is running, even when every tier is off, so the model can
/// always discover the permission model without first bumping into a refused call. Later tools (16.7+) are added
/// only when their tier is on, and the model is expected to call `get_permissions` to find that out.
enum GetPermissionsTool {
    static let name = "get_permissions"

    /// Registers the tool on `server`. `context` is the snapshot captured at startup — replaced wholesale when
    /// permissions change live (16.10).
    static let tool = Tool(
        name: name,
        description: """
            List the Arlowe tools this client is currently allowed to call, and what the user has to turn on \
            to grant more. Always safe to call. Call this when a tool call fails with 'arlowe_not_allowed' \
            so you know what to ask the user for.
            """,
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        annotations: [.readOnly, .idempotent]
    )

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool) { _, _ in
            // Read settings on every call (CWE-367 defence): if the user flipped a tier between
            // `tools/list` and now, the payload still reflects the current truth, so the model is told
            // what's really allowed rather than what was allowed at registration time.
            let settings = live.current.settings
            let output = payload(for: settings)
            let summary = humanSummary(for: settings)
            let encoded = try JSONEncoder.pretty.encode(output)
            let json = String(decoding: encoded, as: UTF8.self)
            let value = try JSONDecoder().decode(Value.self, from: encoded)
            return CallTool.Result(
                content: [.text(summary + "\n\n" + json)],
                structuredContent: value
            )
        }
    }

    /// The structured payload returned from both the tool and tier previews. Shape kept stable: adding fields is OK,
    /// renaming the ones below will break prompts that reference them.
    struct Payload: Encodable, Sendable, Equatable {
        /// Whether MCP is on at all. When `false`, `arlowe mcp serve` wouldn't normally be running — but if an older
        /// MCP client kept a handle open across a disable, the server will still report the current state here.
        let enabled: Bool
        /// Per-tier status, each with the user-facing name of the switch the model should ask the user to toggle.
        let tiers: [TierStatus]
        /// Flat list of tool names this session advertises right now (including `get_permissions` itself).
        let availableTools: [String]
    }

    struct TierStatus: Encodable, Sendable, Equatable {
        let name: String
        let allowed: Bool
        let describes: String
        let settingPath: String
    }

    static func payload(for settings: MCPSettings) -> Payload {
        Payload(
            enabled: settings.enabled,
            tiers: [
                TierStatus(
                    name: "observe",
                    allowed: settings.observe,
                    describes: "Read current audio state: the system output, each app's output, volumes, mutes.",
                    settingPath: "settings.mcp.observe"
                ),
                TierStatus(
                    name: "adjust",
                    allowed: settings.adjust,
                    describes: "Change volumes and mutes on apps, the system, and specific devices.",
                    settingPath: "settings.mcp.adjust"
                ),
                TierStatus(
                    name: "route",
                    allowed: settings.route,
                    describes: "Send an app's audio to a chosen device, clear a route, or change the system default output.",
                    settingPath: "settings.mcp.route"
                ),
            ],
            availableTools: MCPToolRegistry.advertisedNames(for: settings)
        )
    }

    /// A one-line text summary beside the structured payload, for text-first MCP clients that don't render JSON.
    static func humanSummary(for settings: MCPSettings) -> String {
        let allowed = [MCPSettings.Tier.observe, .adjust, .route].filter { settings.tiers[$0] == true }
        if allowed.isEmpty {
            return "MCP master is on but no tiers are allowed. Ask the user to enable observe, adjust, or route."
        }
        let joined = allowed.map { $0.rawValue }.joined(separator: ", ")
        return "Allowed tiers: \(joined)."
    }
}

private extension JSONEncoder {
    static let pretty: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return e
    }()
}
