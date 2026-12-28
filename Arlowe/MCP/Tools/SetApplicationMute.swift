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

    static let doc = MCPToolDoc(
        title: "Set application mute",
        category: "Apps",
        argumentExample: [
            "bundleId": "com.spotify.client",
            "muted": true,
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string", "description": "The app's bundle id."],
                "name": ["type": "string", "description": "The app's display name."],
                "muted": ["type": "boolean", "description": "The rule's new mute state."],
                "volume": ["type": "number", "description": "The rule's volume, 0–1. Unchanged by this call."],
                "deviceName": ["type": "string", "description": "The main destination's device name."],
            ],
            "required": ["bundleId", "muted", "volume"],
        ],
        outputExample: [
            "bundleId": "com.spotify.client",
            "name": "Spotify",
            "muted": true,
            "volume": 0.5,
            "deviceName": "AirPods",
        ],
        errors: [
            .init(.needsRule,
                  title: "No rule for app",
                  description: "The app has no Arlowe rule to mute. Route it first and retry."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running. Ask the user to open it."),
        ],
        usageExamples: [
            .init(
                prompt: "Mute Discord.",
                behaviour: "The MCP client calls this tool with `muted: true`, silencing Discord's rule without changing its volume value."
            ),
            .init(
                prompt: "Unmute Spotify.",
                behaviour: "The MCP client calls this tool with `muted: false`, restoring Spotify to the volume it had before it was muted."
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
