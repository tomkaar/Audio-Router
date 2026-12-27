import Foundation
import MCP

/// `set_application_output`: route one app to a specific device (Phase 16.9). Creates the rule if the app doesn't
/// have one yet, replaces the main destination otherwise. `deviceUID == "default"` (sentinel) sets the rule to
/// follow the system default output. Collapses multi-destination rules to a single destination — Arlowe panel
/// users can still fan out, but the model doesn't need that shape.
enum SetApplicationOutputTool {
    static let name = "set_application_output"

    /// Reserved value for the model's `deviceUID` to mean "whatever the system default is right now".
    static let followSystemDefaultToken = "default"

    struct Arguments: Decodable, Sendable {
        let bundleId: String
        /// Either a device UID from `list_audio_devices`, or `"default"` to follow the system default output.
        let deviceUID: String
    }

    struct Payload: Encodable, Sendable {
        let bundleId: String
        let name: String?
        let deviceUID: String?
        let deviceName: String?
        let followsSystemDefault: Bool
        let status: String
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let putRule: API.PutRule
            if arguments.deviceUID == followSystemDefaultToken {
                putRule = API.PutRule(deviceUID: nil, followsSystemDefault: true, appName: nil, volume: nil, muted: nil)
            } else {
                let state = try await context.appClient.fetchState()
                guard state.devices.contains(where: { $0.uid == arguments.deviceUID }) else {
                    return MCPToolResult.failure(
                        .unknownDevice,
                        summary: "No output device with UID '\(arguments.deviceUID)'.",
                        hint: "Call list_audio_devices for the current UIDs, or pass 'default' to follow the system default."
                    )
                }
                putRule = API.PutRule(deviceUID: arguments.deviceUID, followsSystemDefault: false, appName: nil, volume: nil, muted: nil)
            }
            let body = try JSONEncoder().encode(putRule)
            let responseData = try await context.appClient.put("/v1/rules/\(percentEncode(arguments.bundleId))", body)
            let rule = try JSONDecoder().decode(API.Rule.self, from: responseData)
            let payload = Payload(
                bundleId: rule.bundleId, name: rule.appName, deviceUID: rule.deviceUID, deviceName: rule.deviceName,
                followsSystemDefault: rule.followsSystemDefault, status: rule.status
            )
            let destination = rule.followsSystemDefault ? "the system default" : (rule.deviceName ?? "the chosen device")
            return MCPToolResult.ok(summary: "\(rule.appName ?? rule.bundleId) → \(destination) (\(rule.status)).", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Route one app's audio to a specific output device. Creates the rule if missing, replaces the \
            main destination if present. Pass `"default"` as deviceUID to make the rule follow the system \
            default output. Fails with `unknown_device` for an unrecognised UID.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string", "description": "The app's bundle id."],
                "deviceUID": ["type": "string", "description": "A device UID from list_audio_devices, or the literal 'default' to follow the system default."],
            ],
            "required": ["bundleId", "deviceUID"],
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
