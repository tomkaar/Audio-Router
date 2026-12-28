import Foundation
import MCP

/// `show_input`: bring an input device back into the panel's pickers (phase 12). Mirrors `arlowe inputs show` —
/// works for a hidden disconnected input too, by the name Arlowe remembers.
enum ShowInputTool {
    static let name = "show_input"

    struct Arguments: Decodable, Sendable {
        let deviceUID: String
    }

    struct Payload: Encodable, Sendable {
        let deviceUID: String
        let deviceName: String?
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard let hidden = state.hiddenInputs.first(where: { $0.deviceUID == arguments.deviceUID }) else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No hidden input with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_input_devices — only inputs listed under `hiddenInputs` can be shown."
                )
            }
            try await context.appClient.delete("/v1/hidden-inputs/\(percentEncode(arguments.deviceUID))")
            let name = hidden.deviceName ?? hidden.deviceUID
            return MCPToolResult.ok(
                summary: "Showed input \(name) in the pickers again.",
                payload: Payload(deviceUID: hidden.deviceUID, deviceName: hidden.deviceName)
            )
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Show a hidden input device in the panel's pickers again. Works for a hidden input that's \
            unplugged too, by the name Arlowe remembers. Validates the deviceUID against the current \
            hidden-inputs list: fails with `unknown_device` for a UID that isn't hidden.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["deviceUID": ["type": "string", "description": "A hidden input's UID (see `hiddenInputs` in get_audio_state)."]],
            "required": ["deviceUID"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Show input device",
        category: "Inputs",
        argumentExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string"],
                "deviceName": ["type": "string", "description": "The name the input was hidden under, so the caller can confirm it."],
            ],
            "required": ["deviceUID"],
        ],
        outputExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
            "deviceName": "MacBook Pro Microphone",
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Not hidden",
                  description: "The UID isn't in `state.hiddenInputs`. Only inputs listed there can be shown again. Call `get_audio_state` to see the current list."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so settings.json can't be updated."),
        ],
        usageExamples: [
            .init(
                prompt: "Un-hide the display's microphone — I want to use it again.",
                behaviour: "The MCP client checks `get_audio_state` for the matching entry in `hiddenInputs`, then calls this tool with its UID."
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
