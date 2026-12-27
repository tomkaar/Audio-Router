import Foundation
import MCP

/// `set_application_volume`: change the volume of one app's rule (Phase 16.8). Requires an existing rule — without
/// one the app plays untapped on the system default, with no Arlowe volume to change. The model should then call
/// a route tool first (or ask the user to); this tool refuses with `needs_rule` so the model can detect that.
enum SetApplicationVolumeTool {
    static let name = "set_application_volume"

    struct Arguments: Decodable, Sendable {
        let bundleId: String
        let volume: Double
    }

    struct Payload: Encodable, Sendable {
        let bundleId: String
        let name: String?
        let volume: Double
        let muted: Bool
        let deviceName: String?
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        if let bad = MCPToolResult.rejectInvalidVolume(arguments.volume) { return bad }
        return await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard state.rules.first(where: { $0.bundleId == arguments.bundleId }) != nil else {
                return MCPToolResult.failure(
                    .needsRule,
                    summary: "'\(arguments.bundleId)' has no rule in Arlowe, so there's no volume to change.",
                    hint: "Route it first (e.g. set_application_output when that tool lands), then retry."
                )
            }
            let body = try JSONEncoder().encode(API.PutRule(deviceUID: nil, followsSystemDefault: nil, appName: nil, volume: arguments.volume, muted: nil))
            let responseData = try await context.appClient.put("/v1/rules/\(percentEncode(arguments.bundleId))", body)
            let rule = try JSONDecoder().decode(API.Rule.self, from: responseData)
            let payload = Payload(bundleId: rule.bundleId, name: rule.appName, volume: rule.volume, muted: rule.muted, deviceName: rule.deviceName)
            let percent = Int((rule.volume * 100).rounded())
            return MCPToolResult.ok(summary: "\(rule.appName ?? rule.bundleId) volume → \(percent)%\(rule.muted ? " (muted)" : "").", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Set the Arlowe rule's volume for one app, 0–1. Requires a rule to exist. Perceptual (0.5 sounds \
            about half as loud). Does not unmute. Fails with `needs_rule` when the app has no rule and \
            `invalid_volume` when out of range.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string", "description": "The app's bundle id."],
                "volume": ["type": "number", "minimum": 0, "maximum": 1, "description": "Rule volume, 0–1."],
            ],
            "required": ["bundleId", "volume"],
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

/// Percent-encode a path segment conservatively (a bundle id contains dots only, but the path receives it verbatim).
func percentEncode(_ segment: String) -> String {
    segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? segment
}
