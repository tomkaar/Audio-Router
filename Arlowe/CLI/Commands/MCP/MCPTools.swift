import ArgumentParser
import ArloweContracts
import Foundation

extension MCP {
    /// `arlowe mcp tools [--json]`: lists the tools the MCP server would advertise right now, based on the
    /// current tier flags in settings.json. For `--json` prints an array of names, suitable for piping to jq.
    struct Tools: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List the MCP tools currently advertised to clients."
        )

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let settings = MCPSettings.read(from: MCPToolContext.defaultSettingsURL)
                let names = MCPToolRegistry.advertisedNames(for: settings)
                if output.json {
                    print(try JSONOutput.pretty(names))
                } else if !settings.enabled {
                    print("MCP is disabled. `arlowe mcp enable` to turn it on.")
                    print("(When enabled, these tools would be advertised: \(names.joined(separator: ", ")))")
                } else {
                    for name in names { print(name) }
                }
            }
        }
    }
}
