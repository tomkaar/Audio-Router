import ArgumentParser

/// `arlowe mcp …`: the Model Context Protocol server (Phase 16). All MCP-related subcommands live under this one
/// namespace — serve, config, tools, status, enable/disable, allow/deny — so users can discover everything about
/// MCP via `arlowe mcp --help`.
///
/// `arlowe mcp` alone prints help: nothing to do without a subcommand. Additional subcommands (config, tools,
/// status, enable/disable, allow/deny) land in later steps (16.11).
struct MCP: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mcp",
        abstract: "Run and manage Arlowe's MCP server for AI clients.",
        discussion: """
            Exposes Arlowe's audio controls to configured AI clients (Claude Desktop, Cursor, …) over the Model \
            Context Protocol. Opt-in — the master switch lives in the panel's MCP Server section, or via a later \
            `arlowe mcp enable`, and defaults off.
            """,
        subcommands: [Serve.self, Config.self, Status.self, Tools.self, Enable.self, Disable.self, Allow.self, Deny.self, DumpTools.self]
    )
}
