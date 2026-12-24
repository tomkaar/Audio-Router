import Foundation
import MCP

/// The MCP server's lifecycle: construct a `Server`, attach the stdio transport (JSON-RPC over stdin/stdout, the
/// canonical MCP wire for a client-spawned server), register tier-gated tools, watch `settings.json` for live
/// changes, and keep the server alive until the client disconnects — or until the user flips the master switch
/// off in the panel, at which point the server exits cleanly.
///
/// **Live reconciliation (Phase 16.10):** a `DispatchSource`-backed watcher yields a `.changed` event on each
/// write/rename of `settings.json`. On each event we re-read the `mcp` sub-object, diff against the current
/// registrations, remove tools whose tier is now off and add tools whose tier is now on. The SDK auto-emits
/// `notifications/tools/list_changed` on every add/remove because the server was created with
/// `tools.listChanged: true`. A tier-flip settles to the model within one file-write + ~50ms re-open window.
enum MCPServer {
    static func run(context initial: MCPToolContext) async throws {
        MCPLog.info("arlowe mcp serve starting, version \(CLIVersion.current)")

        let server = Server(
            name: "arlowe",
            version: CLIVersion.current,
            capabilities: .init(tools: .init(listChanged: true))
        )

        let live = MCPLiveContext(initial)
        var registrations = await MCPToolRegistry.register(on: server, context: initial)
        MCPLog.info("tools advertised: \(registrations.keys.sorted().joined(separator: ", "))")

        try await server.start(transport: StdioTransport())
        MCPLog.info("ready: handshake available")

        // Watch settings.json for live tier changes. The App writes the file atomically on every panel toggle.
        let watcher = MCPSettingsWatcher(url: initial.settingsURL)
        let watchTask = Task { [server] in
            for await _ in watcher.stream() {
                let fresh = MCPToolContext.fromDisk(settingsURL: initial.settingsURL)
                if fresh.settings == live.current.settings { continue }
                let oldSettings = live.current.settings
                live.update(fresh)
                MCPLog.info("settings changed: \(describe(oldSettings)) → \(describe(fresh.settings))")

                if !fresh.settings.enabled {
                    MCPLog.info("master switch off; exiting cleanly")
                    await server.stop()
                    return
                }

                let newRegistrations = await reconcile(server: server, registrations: registrations, context: fresh)
                registrations = newRegistrations
                MCPLog.info("tools advertised: \(registrations.keys.sorted().joined(separator: ", "))")
            }
        }
        defer { watchTask.cancel() }

        do {
            try await server.waitUntilFinished()
        } catch {
            MCPLog.error("transport error: \(error)")
            throw error
        }
        MCPLog.info("stdio closed; exiting")
    }

    /// Diff the current registration set against the advertised set for `context`, remove what's gone, add
    /// what's new. Tools that stay registered keep their captured context — their per-call reads from `State`
    /// are fresh anyway; the stale-capture window for things like `get_permissions`'s cached payload only shows
    /// in the `tools/list` entry, which the model refreshes on each tier change via `tools/list_changed`.
    private static func reconcile(
        server: Server,
        registrations: [String: Server.ToolRegistration],
        context: MCPToolContext
    ) async -> [String: Server.ToolRegistration] {
        let desired = Set(MCPToolRegistry.advertisedNames(for: context.settings))
        let current = Set(registrations.keys)
        var updated = registrations
        for name in current.subtracting(desired) {
            await updated.removeValue(forKey: name)?.remove()
        }
        for name in desired.subtracting(current) {
            if let reg = await MCPToolRegistry.register(by: name, on: server, context: context) {
                updated[name] = reg
            }
        }
        // Re-register the tools that stayed on both sides so their captured context reflects the current
        // settings (chiefly for `get_permissions`'s baked-in payload).
        for name in desired.intersection(current) {
            await updated.removeValue(forKey: name)?.remove()
            if let reg = await MCPToolRegistry.register(by: name, on: server, context: context) {
                updated[name] = reg
            }
        }
        return updated
    }

    private static func describe(_ s: MCPSettings) -> String {
        let flags = [s.enabled ? "on" : "off",
                     s.observe ? "observe" : nil,
                     s.adjust ? "adjust" : nil,
                     s.route ? "route" : nil].compactMap { $0 }
        return flags.joined(separator: ",")
    }
}
