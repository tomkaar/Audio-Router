import Foundation
import MCP

/// `list_audio_devices`: every output device macOS knows about. Hidden devices (filtered out of the panel's pickers)
/// are included with `isHidden: true` — the model should normally skip them, but still needs to see them because
/// existing rules may route to one.
enum ListAudioDevicesTool {
    static let name = "list_audio_devices"

    static func run(context: MCPToolContext) async -> CallTool.Result {
        await DeviceTools.list(side: .output, context: context)
    }

    static let tool = Tool(
        name: name,
        description: """
            List the output devices currently visible to macOS, with their UIDs, transport, default/hidden \
            flags, and per-device volume/mute. Hidden devices are included so an existing rule routed to \
            one can still be reported.
            """,
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        annotations: [.readOnly, .idempotent]
    )

    static let doc = MCPToolDoc(
        title: "List audio devices",
        category: "Devices",
        argumentExample: .object([:]),
        outputSchema: [
            "type": "object",
            "properties": [
                "devices": [
                    "type": "array",
                    "description": "Output devices macOS knows about. Hidden devices are included with `isHidden: true`.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "deviceUID": ["type": "string"],
                            "name": ["type": "string"],
                            "transport": ["type": "string", "description": "`built-in`, `usb`, `bluetooth`, `hdmi`, `airplay`, `thunderbolt`, `virtual`, `aggregate`, …"],
                            "isDefault": ["type": "boolean"],
                            "volume": ["type": "number", "description": "0–1, the device's own slider. Absent if the device has no volume control."],
                            "muted": ["type": "boolean", "description": "Absent if the device can't mute."],
                            "isHidden": ["type": "boolean"],
                        ],
                        "required": ["deviceUID", "name", "transport", "isDefault", "isHidden"],
                    ],
                ],
            ],
            "required": ["devices"],
        ],
        outputExample: [
            "devices": [
                [
                    "deviceUID": "BuiltInSpeakerDevice",
                    "name": "MacBook Pro Speakers",
                    "transport": "built-in",
                    "isDefault": true,
                    "volume": 0.6,
                    "muted": false,
                    "isHidden": false,
                ],
                [
                    "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
                    "name": "EarPods",
                    "transport": "usb",
                    "isDefault": false,
                    "volume": 0.5,
                    "muted": false,
                    "isHidden": false,
                ],
            ],
        ],
        errors: [
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so the device list can't be read."),
        ],
        usageExamples: [
            .init(
                prompt: "What output devices do I have?",
                behaviour: "The MCP client calls this tool and lists each entry's `name` plus which one is the default."
            ),
            .init(
                prompt: "What's the UID of the EarPods?",
                behaviour: "The MCP client calls this tool and looks up the entry whose `name` matches, usually before a `set_device_volume` or `set_default_output` call."
            ),
        ]
    )
}
