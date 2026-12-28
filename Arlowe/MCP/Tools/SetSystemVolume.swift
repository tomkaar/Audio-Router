import Foundation
import MCP

/// `set_system_volume`: the macOS volume slider's value (Phase 16.8). Changes the default output device's own
/// volume or mute — the same thing the slider does. At least one of `volume` and `muted` must be given; both are
/// allowed and independent (setting volume doesn't unmute).
enum SetSystemVolumeTool {
    static let name = "set_system_volume"

    struct Arguments: Decodable, Sendable {
        let volume: Double?
        let muted: Bool?
    }

    struct Payload: Encodable, Sendable {
        let deviceName: String
        let volume: Double?
        let muted: Bool?
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        if let bad = MCPToolResult.rejectInvalidVolume(arguments.volume) { return bad }
        guard arguments.volume != nil || arguments.muted != nil else {
            return MCPToolResult.failure(
                .invalidVolume,
                summary: "set_system_volume needs at least one of `volume` or `muted`.",
                hint: "Pass `{\"volume\": 0.5}`, `{\"muted\": true}`, or both."
            )
        }
        return await MCPToolResult.withApp(context) {
            let body = try JSONEncoder().encode(API.PutVolume(volume: arguments.volume, muted: arguments.muted))
            let responseData = try await context.appClient.put("/v1/system-volume", body)
            let sv = try JSONDecoder().decode(API.SystemVolume.self, from: responseData)
            let payload = Payload(deviceName: sv.deviceName, volume: sv.volume, muted: sv.muted)
            let parts = [
                sv.volume.map { "volume \(Int(($0 * 100).rounded()))%" },
                sv.muted.map { $0 ? "muted" : "unmuted" },
            ].compactMap { $0 }
            return MCPToolResult.ok(summary: "System \(parts.joined(separator: ", ")) on \(sv.deviceName).", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Set the macOS system volume and/or mute on the default output. At least one of `volume` (0–1) \
            or `muted` is required; both are independent. Fails with `invalid_volume` when neither is given \
            or `volume` is out of range.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "volume": ["type": "number", "minimum": 0, "maximum": 1],
                "muted": ["type": "boolean"],
            ],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Set system volume",
        category: "System",
        argumentExample: [
            "volume": 0.3,
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceName": ["type": "string", "description": "The default output device the change applied to."],
                "volume": ["type": "number", "description": "The new system volume, 0–1. Absent if the device has no volume control."],
                "muted": ["type": "boolean", "description": "The new mute state. Absent if the device can't mute."],
            ],
            "required": ["deviceName"],
        ],
        outputExample: [
            "deviceName": "MacBook Pro Speakers",
            "volume": 0.3,
            "muted": false,
        ],
        errors: [
            .init(.invalidVolume,
                  title: "Invalid volume",
                  description: "Either neither `volume` nor `muted` was given, or `volume` was outside 0–1. Pass at least one field; scale percentages to 0–1."),
            .init(.appRefused,
                  title: "Device refused",
                  description: "The App rejected the change — usually because the default output has no volume control (e.g. HDMI) or no mute. Inspect the hint for the App's own code."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running. Ask the user to open it."),
        ],
        usageExamples: [
            .init(
                prompt: "Turn the volume down to 30%.",
                behaviour: "The MCP client scales to 0.3 and calls this tool, moving the macOS system slider on whichever device is currently the default output."
            ),
            .init(
                prompt: "Mute my Mac.",
                behaviour: "The MCP client calls this tool with `muted: true`, silencing the default output without changing its volume value."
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
