import ArgumentParser
import Foundation

extension MCP {
    /// `arlowe mcp serve`: run the MCP server over stdio. Launched by the MCP client (Claude Desktop, Cursor, …);
    /// humans shouldn't run it by hand.
    ///
    /// Reads `settings.mcp` from `~/Library/Application Support/Arlowe/settings.json` at startup. When the master
    /// switch is off — including the "no settings.json yet" case, which reads as all-false defaults — `serve` logs a
    /// one-line reason to stderr and exits non-zero without opening the stdio transport. MCP clients surface the
    /// non-zero exit as a startup failure, so a user who has't opted in sees the refusal there rather than a
    /// silently-running server that refuses every call.
    struct Serve: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "serve",
            abstract: "Serve the MCP protocol over stdio for an AI client.",
            discussion: """
                Started by the MCP client over stdio; stdout is reserved for the protocol, stderr for logs. Normally \
                there's no reason to run this by hand — the MCP client launches it when you've configured Arlowe as \
                one of its servers (see `arlowe mcp config`, coming in a later step). Refuses to start when MCP is \
                not enabled in Arlowe's settings.
                """
        )

        @Flag(name: .shortAndLong, help: "Log every tool call's arguments and result summary.")
        var verbose = false

        @Flag(name: .shortAndLong, help: "Log only errors.")
        var quiet = false

        /// Satisfies `AsyncParsableCommand`'s protocol witness. `main.swift` calls `runAsync()` instead of this,
        /// because Swift 6 overload resolution picks `ParsableCommand`'s synchronous `run()` default over our async
        /// override even inside `await` — see `CLI/main.swift` for the full note.
        mutating func run() async throws { try await runAsync() }

        func runAsync() async throws {
            if verbose { MCPLog.setVerbosity(.debug) }
            if quiet { MCPLog.setVerbosity(.error) }

            let context = MCPToolContext.fromDisk()
            guard context.settings.enabled else {
                MCPLog.error("""
                    MCP is not enabled. Open Arlowe, scroll to the MCP Server section and flip Enable on, then \
                    turn on the tiers you want (observe / adjust / route). Settings file: \
                    \(context.settingsURL.path).
                    """)
                throw ExitCode(2)
            }

            try await MCPServer.run(context: context)
        }
    }
}
