import Foundation
import MCP

/// `set_application_mute`: mute or unmute one app's rule (Phase 16.8). Same rule-required constraint as
/// `set_application_volume`; without a rule the app plays untapped on the default output and there is nothing
/// Arlowe can silence.
enum SetApplicationMuteTool {
    static let name = "set_application_mute"

    struct Arguments: Decodable, Sendable {
        let bundleId: String
        let muted: Bool
    }

    struct Payload: Encodable, Sendable {
        let bundleId: String
        let name: String?
        let muted: Bool
        let volume: Double
        let deviceName: String?
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard state.rules.first(where: { $0.bundleId == arguments.bundleId }) != nil else {
                return MCPToolResult.failure(
                    .needsRule,
                    summary: "'\(arguments.bundleId)' has no rule in Arlowe to mute.",
                    hint: "Route it first, then retry."
                )
            }
            let body = try JSONEncoder().encode(API.PutRule(deviceUID: nil, followsSystemDefault: nil, appName: nil, volume: nil, muted: arguments.muted))
            let responseData = try await context.appClient.put("/v1/rules/\(percentEncode(arguments.bundleId))", body)
            let rule = try JSONDecoder().decode(API.Rule.self, from: responseData)
            let payload = Payload(bundleId: rule.bundleId, name: rule.appName, muted: rule.muted, volume: rule.volume, deviceName: rule.deviceName)
            let label = rule.muted ? "muted" : "unmuted"
            return MCPToolResult.ok(summary: "\(rule.appName ?? rule.bundleId) \(label).", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Mute or unmute one app's rule. Independent of volume — unmuting brings the same level back. \
            Fails with `needs_rule` when the app has no rule in Arlowe.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string", "description": "The app's bundle id."],
                "muted": ["type": "boolean", "description": "true to silence, false to restore sound."],
            ],
            "required": ["bundleId", "muted"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
