import ArgumentParser
import Foundation

extension MCP {
    /// `arlowe mcp config`: prints the JSON snippet to paste into an MCP client's config (Claude Desktop,
    /// Cursor, …). No App needed, no permission needed — this is read-only metadata about *this* binary.
    ///
    /// The absolute path we print is the resolved path of the running `arlowe-cli` so a user with two installed
    /// copies (Debug vs Release) gets the right one.
    struct Config: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Print the MCP client config snippet for Arlowe.",
            discussion: """
                Paste the JSON into your MCP client's config and restart it. For Claude Desktop that's \
                ~/Library/Application Support/Claude/claude_desktop_config.json; add the 'arlowe' server under \
                its 'mcpServers' object.
                """
        )

        func run() throws {
            let binary = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? "arlowe"
            let snippet: [String: Any] = [
                "mcpServers": [
                    "arlowe": [
                        "command": binary,
                        "args": ["mcp", "serve"],
                    ]
                ]
            ]
            let data = try JSONSerialization.data(
                withJSONObject: snippet,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            print(String(decoding: data, as: UTF8.self))
        }
    }
}
