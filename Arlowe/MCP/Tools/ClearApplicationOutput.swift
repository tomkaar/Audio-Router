import Foundation
import MCP

/// `clear_application_output`: remove an app's rule (Phase 16.9). The app plays untapped on the system default
/// output again. Returns success even when the app had no rule — matching the API's 204-whether-or-not semantics.
enum ClearApplicationOutputTool {
    static let name = "clear_application_output"

    struct Arguments: Decodable, Sendable {
        let bundleId: String
    }

    struct Payload: Encodable, Sendable {
        let bundleId: String
        let hadRule: Bool
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            let hadRule = state.rules.contains { $0.bundleId == arguments.bundleId }
            try await context.appClient.delete("/v1/rules/\(percentEncode(arguments.bundleId))")
            let payload = Payload(bundleId: arguments.bundleId, hadRule: hadRule)
            let line = hadRule
                ? "Rule for '\(arguments.bundleId)' removed; the app now plays on the system default."
                : "No rule for '\(arguments.bundleId)'; nothing to remove."
            return MCPToolResult.ok(summary: line, payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Remove one app's rule so it plays on the system default output. Succeeds even when the app had \
            no rule (idempotent). The response includes `hadRule` so callers can tell the two cases apart.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["bundleId": ["type": "string", "description": "The app's bundle id."]],
            "required": ["bundleId"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Clear application output",
        category: "Apps",
        argumentExample: [
            "bundleId": "com.spotify.client",
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string"],
                "hadRule": ["type": "boolean", "description": "True when a rule existed and was removed; false when the call was a no-op."],
            ],
            "required": ["bundleId", "hadRule"],
        ],
        outputExample: [
            "bundleId": "com.spotify.client",
            "hadRule": true,
        ],
        errors: [
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running."),
        ],
        usageExamples: [
            .init(
                prompt: "Stop routing Spotify.",
                behaviour: "The MCP client calls this tool with Spotify's bundle id; the rule is removed and Spotify plays on the system default output again. `hadRule` tells the caller whether something was actually removed."
            ),
        ]
    )

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
