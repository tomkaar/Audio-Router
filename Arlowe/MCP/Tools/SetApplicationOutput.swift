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

    static let doc = MCPToolDoc(
        title: "Route application output",
        category: "Apps",
        argumentExample: [
            "bundleId": "com.spotify.client",
            "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string"],
                "name": ["type": "string"],
                "deviceUID": ["type": "string", "description": "The destination device's UID. Absent when the rule follows the system default."],
                "deviceName": ["type": "string", "description": "The destination's display name."],
                "followsSystemDefault": ["type": "boolean"],
                "status": ["type": "string", "description": "`active`, `waiting-for-app`, `device-missing`, `pending`, …"],
            ],
            "required": ["bundleId", "followsSystemDefault", "status"],
        ],
        outputExample: [
            "bundleId": "com.spotify.client",
            "name": "Spotify",
            "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
            "deviceName": "AirPods",
            "followsSystemDefault": false,
            "status": "active",
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Unknown device",
                  description: "No output device with that UID is listed in `list_audio_devices`. Validate with that tool first, or pass the literal `\"default\"` to follow the system default output."),
            .init(.appRefused,
                  title: "Routing failed",
                  description: "The App couldn't set up the rule — e.g. the device became unavailable between `list_audio_devices` and this call, or audio capture permission was revoked. The hint carries the App's own code."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running."),
        ],
        usageExamples: [
            .init(
                prompt: "Send Spotify to my EarPods.",
                behaviour: "The MCP client calls `list_audio_devices`, finds the EarPods UID, and calls this tool with it. Creates a rule if Spotify didn't have one; otherwise updates the main destination."
            ),
            .init(
                prompt: "Make Discord follow the system default output again.",
                behaviour: "The MCP client calls this tool with `deviceUID: \"default\"`, switching the rule to `followsSystemDefault: true`."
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
