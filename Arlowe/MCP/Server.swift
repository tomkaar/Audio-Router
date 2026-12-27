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

        // Start the settings watcher BEFORE registering tools (CWE-367 defence). Any write that lands
        // between the initial snapshot and the watcher being attached would otherwise be lost; now the
        // watcher's buffer catches those events too and the reconcile loop below applies them.
        let watcher = MCPSettingsWatcher(url: initial.settingsURL)
        var events = watcher.stream().makeAsyncIterator()

        let live = MCPLiveContext(initial)
        var registrations = await MCPToolRegistry.register(on: server, live: live)
        MCPLog.info("tools advertised: \(registrations.keys.sorted().joined(separator: ", "))")

        try await server.start(transport: StdioTransport())
        MCPLog.info("ready: handshake available")

        // Belt-and-braces: re-read the file once now, after the server is up. Closes the race where a
        // settings write happens between the initial snapshot and the watcher subscribing (a fresh event
        // may not yet have fired by this point, but the current file is the truth either way).
        let fresh = MCPToolContext.fromDisk(settingsURL: initial.settingsURL)
        if fresh.settings != live.current.settings {
            let oldSettings = live.current.settings
            live.update(fresh)
            MCPLog.info("settings changed during startup: \(describe(oldSettings)) → \(describe(fresh.settings))")
            if !fresh.settings.enabled {
                MCPLog.info("master switch off; exiting cleanly")
                await server.stop()
                return
            }
            registrations = await reconcile(server: server, registrations: registrations, live: live)
            MCPLog.info("tools advertised: \(registrations.keys.sorted().joined(separator: ", "))")
        }

        let watchTask = Task { [server] in
            while let _ = await events.next() {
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

                let newRegistrations = await reconcile(server: server, registrations: registrations, live: live)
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

    /// Diff the current registration set against the advertised set for `live.current`, remove what's gone,
    /// add what's new. Tools that stay registered already capture `live` (not a snapshot), so their handlers
    /// see the fresh settings on every call without any re-registration dance; the model still gets
    /// `tools/list_changed` for additions and removals.
    private static func reconcile(
        server: Server,
        registrations: [String: Server.ToolRegistration],
        live: MCPLiveContext
    ) async -> [String: Server.ToolRegistration] {
        let desired = Set(MCPToolRegistry.advertisedNames(for: live.current.settings))
        let current = Set(registrations.keys)
        var updated = registrations
        for name in current.subtracting(desired) {
            await updated.removeValue(forKey: name)?.remove()
        }
        for name in desired.subtracting(current) {
            if let reg = await MCPToolRegistry.register(by: name, on: server, live: live) {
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
