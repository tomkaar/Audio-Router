import Foundation
import MCP

/// `set_device_volume`: a specific output device's own volume or mute (Phase 16.8), as Control Center sets them.
/// Validates the `deviceUID` against the current device list so `unknown_device` is reported before the App sees
/// the call.
enum SetDeviceVolumeTool {
    static let name = "set_device_volume"

    typealias Arguments = DeviceTools.VolumeArguments

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await DeviceTools.setVolume(side: .output, toolName: name, context: context, arguments: arguments)
    }

    static let tool = Tool(
        name: name,
        description: """
            Set an output device's own volume and/or mute, as Control Center does for it. Setting `volume` \
            also unmutes, unless `muted` is given too. Validates the deviceUID against list_audio_devices before sending the change. Fails with `unknown_device` or \
            `invalid_volume`.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string", "description": "The device's UID from list_audio_devices."],
                "volume": ["type": "number", "minimum": 0, "maximum": 1],
                "muted": ["type": "boolean"],
            ],
            "required": ["deviceUID"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Set device volume",
        category: "Devices",
        argumentExample: [
            "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
            "volume": 0.5,
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string", "description": "The output device's UID."],
                "name": ["type": "string", "description": "The display name."],
                "volume": ["type": "number", "description": "The new volume, 0–1. Absent if the device has no volume control."],
                "muted": ["type": "boolean", "description": "The new mute state. Absent if the device can't mute."],
            ],
            "required": ["deviceUID", "name"],
        ],
        outputExample: [
            "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
            "name": "EarPods",
            "volume": 0.5,
            "muted": false,
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Unknown device",
                  description: "No output device with the given UID is listed in `list_audio_devices`. Validate with that tool first — the UID must match exactly, including case and punctuation."),
            .init(.invalidVolume,
                  title: "Invalid volume",
                  description: "Either `volume` was outside 0–1, or neither `volume` nor `muted` was given. Pass at least one; scale percentages to 0–1."),
            .init(.appRefused,
                  title: "Device refused",
                  description: "The device rejected the change — often because it has no volume control (e.g. HDMI) or can't mute. The hint carries the App's own code."),
        ],
        usageExamples: [
            .init(
                prompt: "Turn my EarPods down to half volume.",
                behaviour: "The MCP client calls `list_audio_devices`, finds the EarPods UID, then calls this tool with `volume: 0.5` — independently of the system volume or the EarPods' default-ness."
            ),
            .init(
                prompt: "Mute the desk speakers.",
                behaviour: "The MCP client looks up the desk speakers' UID and calls this tool with `muted: true` — a per-device mute that doesn't change the system default."
            ),
        ]
    )
}
