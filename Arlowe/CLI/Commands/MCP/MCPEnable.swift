import ArgumentParser

extension MCP {
    /// `arlowe mcp enable`: flip the master MCP switch on. Starts the App if it isn't running (so the write
    /// survives into settings.json), same as other change commands.
    struct Enable: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Turn the MCP server on.",
            discussion: "Pair with `arlowe mcp allow <tier>` to grant one of observe, adjust, or route."
        )

        func run() throws {
            try ChangeCommand.run { state in MCPSettingsPlan.enable(true, current: state.settings.mcp) }
        }
    }

    /// `arlowe mcp disable`: flip the master MCP switch off. A running `arlowe mcp serve` exits cleanly within
    /// one file-write cycle (16.10).
    struct Disable: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Turn the MCP server off."
        )

        func run() throws {
            try ChangeCommand.run { state in MCPSettingsPlan.enable(false, current: state.settings.mcp) }
        }
    }
}
