import Foundation
import MCP

/// `list_audio_devices`: every output device macOS knows about. Hidden devices (filtered out of the panel's pickers)
/// are included with `isHidden: true` — the model should normally skip them, but still needs to see them because
/// existing rules may route to one.
enum ListAudioDevicesTool {
    static let name = "list_audio_devices"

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
            let devices = state.devices.map { d in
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
            let line = "\(devices.count) output device\(devices.count == 1 ? "" : "s"); default: \(defaultName)."
            return MCPToolResult.ok(summary: line, payload: Payload(devices: devices))
        }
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

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool) { _, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current)
        }
    }
}
