import Foundation
import MCP

/// `set_input_volume`: a specific input device's own gain or mute. Mirrors `set_device_volume` for the input side,
/// as System Settings ▸ Sound ▸ Input does. Validates the `deviceUID` against the current input list so
/// `unknown_device` is reported before the App sees the call.
enum SetInputVolumeTool {
    static let name = "set_input_volume"

    typealias Arguments = DeviceTools.VolumeArguments

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await DeviceTools.setVolume(side: .input, toolName: name, context: context, arguments: arguments)
    }

    static let tool = Tool(
        name: name,
        description: """
            Set an input device's own gain and/or mute, as System Settings ▸ Sound ▸ Input does. Validates \
            the deviceUID against list_input_devices before sending the change. Setting `volume` never \
            unmutes the input. Fails with `unknown_device` or `invalid_volume`.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string", "description": "The input device's UID from list_input_devices."],
                "volume": ["type": "number", "minimum": 0, "maximum": 1],
                "muted": ["type": "boolean"],
            ],
            "required": ["deviceUID"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Set input gain",
        category: "Inputs",
        argumentExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
            "volume": 0.6,
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string"],
                "name": ["type": "string"],
                "volume": ["type": "number", "description": "The new gain, 0–1. Absent if the input has no gain control."],
                "muted": ["type": "boolean", "description": "The new mute state. Absent if the input can't mute."],
            ],
            "required": ["deviceUID", "name"],
        ],
        outputExample: [
            "deviceUID": "BuiltInMicrophoneDevice",
            "name": "MacBook Pro Microphone",
            "volume": 0.6,
            "muted": false,
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Unknown input device",
                  description: "No input device with the given UID is listed in `list_input_devices`. Confirm with that tool first."),
            .init(.invalidVolume,
                  title: "Invalid volume",
                  description: "Either `volume` was outside 0–1, or neither `volume` nor `muted` was given. Pass at least one; scale percentages to 0–1."),
            .init(.appRefused,
                  title: "Input refused",
                  description: "The input rejected the change — usually because it has no settable gain or mute. The hint carries the App's own code."),
        ],
        usageExamples: [
            .init(
                prompt: "Turn my microphone up to 60%.",
                behaviour: "The MCP client calls `list_input_devices`, finds the default input, and calls this tool with `volume: 0.6`."
            ),
            .init(
                prompt: "Mute the mic.",
                behaviour: "The MCP client calls this tool with `muted: true` on the current default input — the familiar \"push to mute\" gesture."
            ),
        ]
    )
}
