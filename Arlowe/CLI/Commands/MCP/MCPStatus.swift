import ArgumentParser
import ArloweContracts
import Foundation

extension MCP {
    /// `arlowe mcp status [--json]`: shows the master switch, each tier, and the list of tools the server would
    /// advertise right now. Reads `settings.json` directly — the App doesn't have to be running (one of the
    /// reasons for 16.6's standalone MCPSettings reader).
    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show the MCP server's current enabled/tier state.",
            discussion: """
                Reads settings.json directly, so works whether the App is running or not. For a live list of \
                advertised tools against a running MCP session use `arlowe mcp tools`.
                """
        )

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let settings = MCPSettings.read(from: MCPToolContext.defaultSettingsURL)
                let names = MCPToolRegistry.advertisedNames(for: settings)
                if output.json {
                    print(try JSONOutput.pretty(JSONView(mcp: settings, advertisedTools: names)))
                } else {
                    print("enabled: \(settings.enabled ? "on" : "off")")
                    print("observe: \(settings.observe ? "on" : "off")")
                    print("adjust:  \(settings.adjust ? "on" : "off")")
                    print("route:   \(settings.route ? "on" : "off")")
                    print("tools:   \(names.count) advertised (\(names.joined(separator: ", ")))")
                }
            }
        }

        struct JSONView: Encodable {
            let mcp: MCPSettings
            let advertisedTools: [String]
        }
    }
}
