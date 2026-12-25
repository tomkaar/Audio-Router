import Foundation
import MCP

/// Registers MCP tools on a `Server` based on the tier flags in `MCPToolContext` (Phase 16.6).
///
/// `get_permissions` is always registered — the model needs a way to find out what it can do when its first few calls
/// get denied. Tier-gated tools are added only when their tier is on: so `set_application_volume` appears in
/// `tools/list` only when `adjust=true`.
///
/// 16.10 reuses `register(by:on:context:)` to add individual tools during live reconciliation; the one-shot
/// `register(on:context:)` below is the convenience for startup.
enum MCPToolRegistry {
    /// Advertises tools on `server` based on the tiers in `context`. Tools that need to talk to the running App
    /// (16.7+) will receive `context` so they can look up the socket path and the current MCP settings when called.
    /// Returns the installed tool registrations keyed by name so the caller can diff + reconcile later (16.10).
    @discardableResult
    static func register(on server: Server, context: MCPToolContext) async -> [String: Server.ToolRegistration] {
        var out: [String: Server.ToolRegistration] = [:]
        for name in advertisedNames(for: context.settings) {
            if let reg = await register(by: name, on: server, context: context) {
                out[name] = reg
            }
        }
        return out
    }

    /// Register one tool by name against a running `Server`. Returns nil when the name has no registered factory
    /// (unknown — would indicate an advertisedNames vs. factory drift).
    static func register(by name: String, on server: Server, context: MCPToolContext) async -> Server.ToolRegistration? {
        switch name {
        case GetPermissionsTool.name: return await GetPermissionsTool.register(on: server, context: context)
        case GetAudioStateTool.name: return await GetAudioStateTool.register(on: server, context: context)
        case ListApplicationsTool.name: return await ListApplicationsTool.register(on: server, context: context)
        case ListAudioDevicesTool.name: return await ListAudioDevicesTool.register(on: server, context: context)
        case GetApplicationTool.name: return await GetApplicationTool.register(on: server, context: context)
        case SetApplicationVolumeTool.name: return await SetApplicationVolumeTool.register(on: server, context: context)
        case SetApplicationMuteTool.name: return await SetApplicationMuteTool.register(on: server, context: context)
        case SetSystemVolumeTool.name: return await SetSystemVolumeTool.register(on: server, context: context)
        case SetDeviceVolumeTool.name: return await SetDeviceVolumeTool.register(on: server, context: context)
        case SetApplicationOutputTool.name: return await SetApplicationOutputTool.register(on: server, context: context)
        case ClearApplicationOutputTool.name: return await ClearApplicationOutputTool.register(on: server, context: context)
        case SetDefaultOutputTool.name: return await SetDefaultOutputTool.register(on: server, context: context)
        default: return nil
        }
    }

    /// Every tool name the registry knows, regardless of tier. Used by the docs snapshot (`arlowe mcp dump-tools`)
    /// to emit every tool's metadata without starting the server. Keep in sync with `register(by:on:context:)`.
    static let allToolNames: [String] = [
        GetPermissionsTool.name,
        GetAudioStateTool.name,
        ListApplicationsTool.name,
        ListAudioDevicesTool.name,
        GetApplicationTool.name,
        SetApplicationVolumeTool.name,
        SetApplicationMuteTool.name,
        SetSystemVolumeTool.name,
        SetDeviceVolumeTool.name,
        SetApplicationOutputTool.name,
        ClearApplicationOutputTool.name,
        SetDefaultOutputTool.name,
    ]

    /// The tool definition (name/description/inputSchema/annotations) for one tool, from its `static let tool` —
    /// no server required. Used by the docs snapshot. Returns nil for an unknown name.
    static func toolDefinition(for name: String) -> Tool? {
        switch name {
        case GetPermissionsTool.name: return GetPermissionsTool.tool
        case GetAudioStateTool.name: return GetAudioStateTool.tool
        case ListApplicationsTool.name: return ListApplicationsTool.tool
        case ListAudioDevicesTool.name: return ListAudioDevicesTool.tool
        case GetApplicationTool.name: return GetApplicationTool.tool
        case SetApplicationVolumeTool.name: return SetApplicationVolumeTool.tool
        case SetApplicationMuteTool.name: return SetApplicationMuteTool.tool
        case SetSystemVolumeTool.name: return SetSystemVolumeTool.tool
        case SetDeviceVolumeTool.name: return SetDeviceVolumeTool.tool
        case SetApplicationOutputTool.name: return SetApplicationOutputTool.tool
        case ClearApplicationOutputTool.name: return ClearApplicationOutputTool.tool
        case SetDefaultOutputTool.name: return SetDefaultOutputTool.tool
        default: return nil
        }
    }

    /// Returns "always" for an ungated tool (e.g. `get_permissions`), otherwise the tier name required to advertise
    /// it ("observe", "adjust", "route"). Derived from `advertisedNames(for:)` so it can't drift from the registry.
    static func tier(for name: String) -> String {
        let ungated = advertisedNames(for: MCPSettings(enabled: true))
        if ungated.contains(name) { return "always" }
        for tier in MCPSettings.Tier.allCases {
            var s = MCPSettings(enabled: true)
            switch tier {
            case .observe: s.observe = true
            case .adjust: s.adjust = true
            case .route: s.route = true
            }
            if advertisedNames(for: s).contains(name) { return tier.rawValue }
        }
        return "unknown"
    }

    /// The names of the tools the registry would advertise for a given settings snapshot. Mirrors what `register`
    /// actually adds to a `Server`; the two grow together as steps 16.7–16.9 land the per-tier tools. Used by
    /// `get_permissions` to tell the model what's reachable without round-tripping through the SDK's list endpoint.
    static func advertisedNames(for settings: MCPSettings) -> [String] {
        var names = [GetPermissionsTool.name]
        if settings.observe {
            names.append(contentsOf: [
                GetAudioStateTool.name,
                ListApplicationsTool.name,
                ListAudioDevicesTool.name,
                GetApplicationTool.name,
            ])
        }
        if settings.adjust {
            names.append(contentsOf: [
                SetApplicationVolumeTool.name,
                SetApplicationMuteTool.name,
                SetSystemVolumeTool.name,
                SetDeviceVolumeTool.name,
            ])
        }
        if settings.route {
            names.append(contentsOf: [
                SetApplicationOutputTool.name,
                ClearApplicationOutputTool.name,
                SetDefaultOutputTool.name,
            ])
        }
        return names
    }
}
