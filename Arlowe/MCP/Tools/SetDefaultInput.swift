import Foundation
import MCP

/// `set_default_input`: change the macOS system default input device, as System Settings ▸ Sound ▸ Input does.
/// Mirrors `set_default_output` for the input side (phase 12). Validates the deviceUID against the input device
/// list before sending the change.
enum SetDefaultInputTool {
    static let name = "set_default_input"

    struct Arguments: Decodable, Sendable {
        let deviceUID: String
    }

    struct Payload: Encodable, Sendable {
        let deviceUID: String
        let name: String
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard state.inputDevices.contains(where: { $0.uid == arguments.deviceUID }) else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No input device with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_input_devices to see the current UIDs."
                )
            }
            let body = try JSONEncoder().encode(API.PutDefaultInput(deviceUID: arguments.deviceUID))
            let responseData = try await context.appClient.put("/v1/default-input", body)
            let device = try JSONDecoder().decode(API.Device.self, from: responseData)
            return MCPToolResult.ok(
                summary: "System default input → \(device.name).",
                payload: Payload(deviceUID: device.uid, name: device.name)
            )
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Change the macOS system default input device, as System Settings ▸ Sound ▸ Input does. \
            Validates the deviceUID against list_input_devices first.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["deviceUID": ["type": "string", "description": "An input device UID from list_input_devices."]],
            "required": ["deviceUID"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Set default input",
        category: "Inputs",
        argumentExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string"],
                "name": ["type": "string"],
            ],
            "required": ["deviceUID", "name"],
        ],
        outputExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
            "name": "MacBook Pro Microphone",
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Unknown input device",
                  description: "No input device with that UID is listed in `list_input_devices`. Validate with that tool first."),
            .init(.appRefused,
                  title: "Default-change refused",
                  description: "The App rejected the change — usually because the input was unplugged between the check and the call."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running."),
        ],
        usageExamples: [
            .init(
                prompt: "Switch my mic to the USB microphone.",
                behaviour: "The MCP client finds the USB mic's UID via `list_input_devices` and calls this tool, moving the macOS default input."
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
