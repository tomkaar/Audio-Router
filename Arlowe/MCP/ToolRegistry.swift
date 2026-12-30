import ArloweContracts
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
    /// One row in the tool table. The table is the source of truth for which tools exist, what tier gates
    /// them, and how they're advertised on a `Server`. `tier == nil` means "always-on" — the row is
    /// advertised whatever the settings. `doc == nil` means the row is a meta tool (today, only
    /// `get_permissions`) with no per-tool doc page.
    ///
    /// Rows are never constructed directly — use `ToolRow.args(...)` for ordinary tools and
    /// `ToolRow.meta(...)` for meta tools. The factories build the `register` closure that applies the
    /// tier guard and calls the tool's `run` function; keeping that wiring inside the factory is the
    /// reason the per-tool `static func register` boilerplate no longer has to exist.
    struct ToolRow: Sendable {
        let name: String
        let tier: MCPSettings.Tier?
        let tool: Tool
        let doc: MCPToolDoc?
        let register: @Sendable (Server, MCPLiveContext) async -> Server.ToolRegistration
    }

    /// The single source of truth for which tools exist, what tier gates each one, and how each one is
    /// advertised on a `Server`. Row order is the advertisement order visible to the model through
    /// `get_permissions`'s `availableTools` field, and asserted by `MCPToolRegistryTests` —
    /// always-on first, then observe, then adjust, then route. All lookups (`advertisedNames(for:)`,
    /// `register(by:on:live:)`, `doc(for:)`, `toolDefinition(for:)`, `tier(for:)`) derive from this
    /// list so a new tool is a single row to add, not five parallel edits.
    static let table: [ToolRow] = [
        .meta(tool: GetPermissionsTool.tool, run: GetPermissionsTool.run),

        .noArgs(tier: .observe, tool: GetAudioStateTool.tool, doc: GetAudioStateTool.doc, run: GetAudioStateTool.run),
        .noArgs(tier: .observe, tool: ListApplicationsTool.tool, doc: ListApplicationsTool.doc, run: ListApplicationsTool.run),
        .noArgs(tier: .observe, tool: ListAudioDevicesTool.tool, doc: ListAudioDevicesTool.doc, run: ListAudioDevicesTool.run),
        .noArgs(tier: .observe, tool: ListInputDevicesTool.tool, doc: ListInputDevicesTool.doc, run: ListInputDevicesTool.run),
        .args(tier: .observe, tool: GetApplicationTool.tool, doc: GetApplicationTool.doc,
              arguments: GetApplicationTool.Arguments.self, run: GetApplicationTool.run),

        .args(tier: .adjust, tool: SetApplicationVolumeTool.tool, doc: SetApplicationVolumeTool.doc,
              arguments: SetApplicationVolumeTool.Arguments.self, run: SetApplicationVolumeTool.run),
        .args(tier: .adjust, tool: SetApplicationMuteTool.tool, doc: SetApplicationMuteTool.doc,
              arguments: SetApplicationMuteTool.Arguments.self, run: SetApplicationMuteTool.run),
        .args(tier: .adjust, tool: SetSystemVolumeTool.tool, doc: SetSystemVolumeTool.doc,
              arguments: SetSystemVolumeTool.Arguments.self, run: SetSystemVolumeTool.run),
        .args(tier: .adjust, tool: SetDeviceVolumeTool.tool, doc: SetDeviceVolumeTool.doc,
              arguments: SetDeviceVolumeTool.Arguments.self, run: SetDeviceVolumeTool.run),
        .args(tier: .adjust, tool: SetInputVolumeTool.tool, doc: SetInputVolumeTool.doc,
              arguments: SetInputVolumeTool.Arguments.self, run: SetInputVolumeTool.run),
        .args(tier: .adjust, tool: HideInputTool.tool, doc: HideInputTool.doc,
              arguments: HideInputTool.Arguments.self, run: HideInputTool.run),
        .args(tier: .adjust, tool: ShowInputTool.tool, doc: ShowInputTool.doc,
              arguments: ShowInputTool.Arguments.self, run: ShowInputTool.run),
        .args(tier: .adjust, tool: RenameDeviceTool.tool, doc: RenameDeviceTool.doc,
              arguments: RenameDeviceTool.Arguments.self, run: RenameDeviceTool.run),

        .args(tier: .route, tool: SetApplicationOutputTool.tool, doc: SetApplicationOutputTool.doc,
              arguments: SetApplicationOutputTool.Arguments.self, run: SetApplicationOutputTool.run),
        .args(tier: .route, tool: ClearApplicationOutputTool.tool, doc: ClearApplicationOutputTool.doc,
              arguments: ClearApplicationOutputTool.Arguments.self, run: ClearApplicationOutputTool.run),
        .args(tier: .route, tool: SetDefaultOutputTool.tool, doc: SetDefaultOutputTool.doc,
              arguments: SetDefaultOutputTool.Arguments.self, run: SetDefaultOutputTool.run),
        .args(tier: .route, tool: SetDefaultInputTool.tool, doc: SetDefaultInputTool.doc,
              arguments: SetDefaultInputTool.Arguments.self, run: SetDefaultInputTool.run),
    ]

    /// Advertises tools on `server` based on the tiers in `live.current`. Each tool captures `live` (not a
    /// snapshot), so handlers see the current settings on every call (CWE-367 defence); the per-call tier
    /// guard in `MCPLiveContext.tierGuard` refuses calls to tools whose tier is revoked between
    /// `tools/list` and the actual call. Returns the installed tool registrations keyed by name so the
    /// caller can diff + reconcile later (16.10).
    @discardableResult
    static func register(on server: Server, live: MCPLiveContext) async -> [String: Server.ToolRegistration] {
        var out: [String: Server.ToolRegistration] = [:]
        for name in advertisedNames(for: live.current.settings) {
            if let reg = await register(by: name, on: server, live: live) {
                out[name] = reg
            }
        }
        return out
    }

    /// Register one tool by name against a running `Server`. Returns nil when no row with this name is in
    /// the table — an unknown name, not a drift bug (the table is the one source of truth).
    static func register(by name: String, on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration? {
        guard let row = table.first(where: { $0.name == name }) else { return nil }
        return await row.register(server, live)
    }

    /// Every tool name the registry knows, regardless of tier. Used by the docs snapshot
    /// (`arlowe mcp dump-tools`) to emit every tool's metadata without starting the server.
    static var allToolNames: [String] { table.map(\.name) }

    /// The rich documentation metadata for one tool, when the tool defines one. Returns nil for a tool
    /// without a `doc` yet (today: only `get_permissions`) — `arlowe mcp dump-tools` then emits `doc: null`
    /// for it, and the docs generator keeps it on the shared tier page until a per-tool doc is written.
    static func doc(for name: String) -> MCPToolDoc? {
        table.first(where: { $0.name == name })?.doc
    }

    /// The tool definition (name/description/inputSchema/annotations) for one tool, from its row's
    /// `tool: Tool` — no server required. Used by the docs snapshot. Returns nil for an unknown name.
    static func toolDefinition(for name: String) -> Tool? {
        table.first(where: { $0.name == name })?.tool
    }

    /// Returns `"always"` for an ungated tool (e.g. `get_permissions`), otherwise the tier name required
    /// to advertise it (`"observe"`, `"adjust"`, `"route"`), or `"unknown"` for a name not in the table.
    /// Read directly from the row's `tier` field — no reverse-engineering through `advertisedNames`.
    static func tier(for name: String) -> String {
        guard let row = table.first(where: { $0.name == name }) else { return "unknown" }
        return row.tier?.rawValue ?? "always"
    }

    /// The names of the tools the registry would advertise for a given settings snapshot. Mirrors what
    /// `register` actually adds to a `Server`. Used by `get_permissions` to tell the model what's
    /// reachable without round-tripping through the SDK's list endpoint. Ignores `settings.enabled` —
    /// the tier guard refuses calls when the master is off; advertisement itself is per-tier.
    static func advertisedNames(for settings: MCPSettings) -> [String] {
        table.compactMap { row in
            guard let tier = row.tier else { return row.name }
            return settings.allows(tier) ? row.name : nil
        }
    }
}

extension MCPToolRegistry.ToolRow {
    /// Build a row for an ordinary (args-taking, tier-gated or tier-ungated) tool. The row's `register`
    /// closure handles `addTool` wiring + per-call tier guard + unpacking `live.current` into the
    /// `MCPToolContext` the tool's `run` expects — mirroring what the per-tool `static func register`
    /// stanza does today, in one place.
    static func args<A: Decodable & Sendable>(
        tier: MCPSettings.Tier?,
        tool: Tool,
        doc: MCPToolDoc?,
        arguments: A.Type,
        run: @escaping @Sendable (MCPToolContext, A) async -> CallTool.Result
    ) -> MCPToolRegistry.ToolRow {
        MCPToolRegistry.ToolRow(
            name: tool.name,
            tier: tier,
            tool: tool,
            doc: doc,
            register: { server, live in
                await server.addTool(tool, arguments: A.self) { args, _ in
                    if let refused = live.tierGuard(for: tool.name) { return refused }
                    return await run(live.current, args)
                }
            }
        )
    }

    /// Build a row for a tier-gated tool that takes no arguments. Four tools fit this shape today —
    /// `get_audio_state`, `list_applications`, `list_audio_devices`, `list_input_devices` — whose
    /// `run(context:)` doesn't take an `Arguments` type and whose `addTool` is called without one.
    static func noArgs(
        tier: MCPSettings.Tier?,
        tool: Tool,
        doc: MCPToolDoc?,
        run: @escaping @Sendable (MCPToolContext) async -> CallTool.Result
    ) -> MCPToolRegistry.ToolRow {
        MCPToolRegistry.ToolRow(
            name: tool.name,
            tier: tier,
            tool: tool,
            doc: doc,
            register: { server, live in
                await server.addTool(tool) { _, _ in
                    if let refused = live.tierGuard(for: tool.name) { return refused }
                    return await run(live.current)
                }
            }
        )
    }

    /// Build a row for a meta tool: no `Arguments`, no per-tool doc, no tier gate at advertisement time.
    /// The tier guard still runs — it's how the master-off case refuses even `get_permissions`.
    static func meta(
        tool: Tool,
        run: @escaping @Sendable (MCPLiveContext) async throws -> CallTool.Result
    ) -> MCPToolRegistry.ToolRow {
        MCPToolRegistry.ToolRow(
            name: tool.name,
            tier: nil,
            tool: tool,
            doc: nil,
            register: { server, live in
                await server.addTool(tool) { _, _ in
                    if let refused = live.tierGuard(for: tool.name) { return refused }
                    return try await run(live)
                }
            }
        )
    }
}
