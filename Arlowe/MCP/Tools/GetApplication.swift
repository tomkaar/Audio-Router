import Foundation
import MCP

/// `get_application`: details for one app by bundle id. The model uses this to confirm an app exists in Arlowe and
/// what its current route/level/mute are, usually right before changing them.
enum GetApplicationTool {
    static let name = "get_application"

    struct Arguments: Decodable, Sendable {
        let bundleId: String
    }

    struct Payload: Encodable, Sendable {
        let bundleId: String
        let name: String
        let isPlaying: Bool
        /// Present when Arlowe has a rule for this app.
        let rule: Rule?

        struct Rule: Encodable, Sendable {
            let deviceUID: String?
            let deviceName: String?
            let followsSystemDefault: Bool
            let volume: Double
            let muted: Bool
            let status: String
        }
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withState(context) { state in
            let bundleId = arguments.bundleId
            guard let app = state.apps.first(where: { $0.bundleId == bundleId })
                ?? state.rules.first(where: { $0.bundleId == bundleId }).map({ rule in
                    API.App(bundleId: rule.bundleId, name: rule.appName ?? bundleId, isPlaying: false)
                }) else {
                return MCPToolResult.failure(
                    .unknownApp,
                    summary: "No app with bundle id '\(bundleId)' in Arlowe right now.",
                    hint: "Call list_applications to see the bundle ids that are currently known."
                )
            }
            let rule = state.rules.first { $0.bundleId == bundleId }.map {
                Payload.Rule(
                    deviceUID: $0.deviceUID,
                    deviceName: $0.deviceName,
                    followsSystemDefault: $0.followsSystemDefault,
                    volume: $0.volume,
                    muted: $0.muted,
                    status: $0.status
                )
            }
            let payload = Payload(bundleId: app.bundleId, name: app.name, isPlaying: app.isPlaying, rule: rule)
            let playing = app.isPlaying ? "playing" : "not playing"
            let ruled = rule == nil ? "no rule" : "routed to \(rule?.deviceName ?? "unknown")"
            return MCPToolResult.ok(summary: "\(app.name) — \(playing); \(ruled).", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Look up one app by its bundle id and return its name, whether it's playing right now, and its \
            Arlowe rule (destination, volume, mute, status) if it has one. Fails with error code \
            'unknown_app' when the bundle id has no running process and no rule.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["bundleId": ["type": "string", "description": "The app's bundle identifier, e.g. 'com.spotify.client'."]],
            "required": ["bundleId"],
            "additionalProperties": false,
        ],
        annotations: [.readOnly, .idempotent]
    )

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
