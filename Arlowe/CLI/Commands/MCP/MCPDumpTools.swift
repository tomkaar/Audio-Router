import ArgumentParser
import Foundation
import MCP

extension MCP {
    /// `arlowe mcp dump-tools`: emits every MCP tool's wire metadata (name, tier, description, inputSchema,
    /// annotations) as JSON. For the docs site to render the per-tool reference pages without hand-writing the
    /// schema — parallel to `arlowe --experimental-dump-help`. Hidden from help: this is a build-time hook, not
    /// a day-to-day command.
    struct DumpTools: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "dump-tools",
            abstract: "Print every MCP tool's wire metadata as JSON (for the docs snapshot).",
            shouldDisplay: false
        )

        func run() throws {
            try CommandRunner.run {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                let entries = MCPToolRegistry.allToolNames.compactMap { name -> Entry? in
                    guard let tool = MCPToolRegistry.toolDefinition(for: name) else { return nil }
                    return Entry(tool: tool, tier: MCPToolRegistry.tier(for: name))
                }
                let data = try encoder.encode(entries)
                print(String(decoding: data, as: UTF8.self))
            }
        }

        /// The tool as serialised by the MCP SDK (name/description/inputSchema/annotations/…) plus the tier string
        /// (`always`, `observe`, `adjust`, or `route`) the registry gates it behind. We encode the tool inline so
        /// the JSON mirrors what the MCP server advertises on `tools/list`, with `tier` as the only extra field.
        private struct Entry: Encodable {
            let tool: Tool
            let tier: String

            private enum ExtraKeys: String, CodingKey { case tier }

            func encode(to encoder: Encoder) throws {
                try tool.encode(to: encoder)
                var container = encoder.container(keyedBy: ExtraKeys.self)
                try container.encode(tier, forKey: .tier)
            }
        }
    }
}
