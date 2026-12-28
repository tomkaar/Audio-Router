import Foundation
import MCP

/// `hide_input`: leave an input device out of the panel's pickers (phase 12). Mirrors `arlowe inputs hide` — hides
/// only the input side: a device with a speaker too stays among the outputs, and the default input stays listed
/// while it's the default. Already-hidden is a no-op.
enum HideInputTool {
    static let name = "hide_input"

    struct Arguments: Decodable, Sendable {
        let deviceUID: String
    }

    struct Payload: Encodable, Sendable {
        let deviceUID: String
        let deviceName: String?
        let isConnected: Bool
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            let knownConnected = state.inputDevices.contains { $0.uid == arguments.deviceUID }
            let knownHidden = state.hiddenInputs.contains { $0.deviceUID == arguments.deviceUID }
            guard knownConnected || knownHidden else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No input device with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_input_devices to see the current UIDs."
                )
            }
            let responseData = try await context.appClient.put("/v1/hidden-inputs/\(percentEncode(arguments.deviceUID))", Data())
            let hidden = try JSONDecoder().decode(API.HiddenDevice.self, from: responseData)
            let name = hidden.deviceName ?? hidden.deviceUID
            return MCPToolResult.ok(
                summary: "Hid input \(name) from the pickers.",
                payload: Payload(deviceUID: hidden.deviceUID, deviceName: hidden.deviceName, isConnected: hidden.isConnected)
            )
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Hide an input device (microphone) from the panel's pickers. Only the input side is hidden: a \
            device with a speaker too stays among the outputs. The default input stays visible while it's \
            the default. Validates the deviceUID against list_input_devices and the hidden-inputs list.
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
        title: "Hide input device",
        category: "Inputs",
        argumentExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string"],
                "deviceName": ["type": "string", "description": "The name to show for the hidden input, from Arlowe's memory."],
                "isConnected": ["type": "boolean", "description": "True if the input is currently plugged in."],
            ],
            "required": ["deviceUID", "isConnected"],
        ],
        outputExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
            "deviceName": "MacBook Pro Microphone",
            "isConnected": true,
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Unknown input device",
                  description: "The UID isn't listed in `list_input_devices` and isn't already in `state.hiddenInputs`. Validate with `list_input_devices` or `get_audio_state` first."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so settings.json can't be updated."),
        ],
        usageExamples: [
            .init(
                prompt: "Hide the display's built-in mic — I never use it.",
                behaviour: "The MCP client finds the input's UID via `list_input_devices` and calls this tool, writing it to the `hiddenInputs` list in settings.json."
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
