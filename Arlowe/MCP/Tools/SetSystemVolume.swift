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

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
