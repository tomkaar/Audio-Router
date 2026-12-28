import Foundation
import MCP

/// `list_input_devices`: every input device (microphone) macOS knows about. Mirrors `list_audio_devices` for the
/// input side (phase 12). Hidden inputs (filtered out of the panel's pickers) are included with `isHidden: true` —
/// the model should normally skip them, but still needs to see them because the default input or an existing use
/// may be one.
enum ListInputDevicesTool {
    static let name = "list_input_devices"

    struct Payload: Encodable, Sendable {
        let devices: [Device]

        struct Device: Encodable, Sendable {
            let deviceUID: String
            let name: String
            let transport: String
            let isDefault: Bool
            let volume: Double?
            let muted: Bool?
            let isHidden: Bool
        }
    }

    static func run(context: MCPToolContext) async -> CallTool.Result {
        await MCPToolResult.withState(context) { state in
            let devices = state.inputDevices.map { d in
                Payload.Device(
                    deviceUID: d.uid,
                    name: d.name,
                    transport: d.transport,
                    isDefault: d.isDefault,
                    volume: d.volume,
                    muted: d.muted,
                    isHidden: d.isHidden
                )
            }
            let defaultName = devices.first { $0.isDefault }?.name ?? "none"
            let line = "\(devices.count) input device\(devices.count == 1 ? "" : "s"); default: \(defaultName)."
            return MCPToolResult.ok(summary: line, payload: Payload(devices: devices))
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            List the input devices (microphones) currently visible to macOS, with their UIDs, transport, \
            default/hidden flags, and per-device gain/mute. Hidden inputs are included so the default input \
            or an existing use that lands on one can still be reported.
            """,
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        annotations: [.readOnly, .idempotent]
    )

    static let doc = MCPToolDoc(
        title: "List input devices",
        category: "Inputs",
        argumentExample: .object([:]),
        outputSchema: [
            "type": "object",
            "properties": [
                "devices": [
                    "type": "array",
                    "description": "Input devices (microphones) macOS knows about. Hidden inputs are included.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "deviceUID": ["type": "string"],
                            "name": ["type": "string"],
                            "transport": ["type": "string"],
                            "isDefault": ["type": "boolean"],
                            "volume": ["type": "number", "description": "0–1 input gain. Absent if the input has no gain control."],
                            "muted": ["type": "boolean", "description": "Absent if the input can't mute."],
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
                    "deviceUID": "BuiltInMicrophoneDevice",
                    "name": "MacBook Pro Microphone",
                    "transport": "built-in",
                    "isDefault": true,
                    "volume": 0.5,
                    "muted": false,
                    "isHidden": false,
                ],
            ],
        ],
        errors: [
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so the input list can't be read."),
        ],
        usageExamples: [
            .init(
                prompt: "What microphones can I use?",
                behaviour: "The MCP client calls this tool and lists each input's `name`, flagging the current default."
            ),
        ]
    )

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool) { _, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current)
        }
    }
}
