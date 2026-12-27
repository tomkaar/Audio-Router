import Foundation
import MCP

/// `set_device_volume`: a specific output device's own volume or mute (Phase 16.8), as Control Center sets them.
/// Validates the `deviceUID` against the current device list so `unknown_device` is reported before the App sees
/// the call.
enum SetDeviceVolumeTool {
    static let name = "set_device_volume"

    struct Arguments: Decodable, Sendable {
        let deviceUID: String
        let volume: Double?
        let muted: Bool?
    }

    struct Payload: Encodable, Sendable {
        let deviceUID: String
        let name: String
        let volume: Double?
        let muted: Bool?
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        if let bad = MCPToolResult.rejectInvalidVolume(arguments.volume) { return bad }
        guard arguments.volume != nil || arguments.muted != nil else {
            return MCPToolResult.failure(
                .invalidVolume,
                summary: "set_device_volume needs at least one of `volume` or `muted`.",
                hint: "Pass `{\"deviceUID\":\"…\",\"volume\": 0.5}`, add `muted`, or both."
            )
        }
        return await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard state.devices.contains(where: { $0.uid == arguments.deviceUID }) else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No output device with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_audio_devices to see the current UIDs."
                )
            }
            let body = try JSONEncoder().encode(API.PutVolume(volume: arguments.volume, muted: arguments.muted))
            let responseData = try await context.appClient.put("/v1/devices/\(percentEncode(arguments.deviceUID))/volume", body)
            let device = try JSONDecoder().decode(API.Device.self, from: responseData)
            let payload = Payload(deviceUID: device.uid, name: device.name, volume: device.volume, muted: device.muted)
            let parts = [
                device.volume.map { "volume \(Int(($0 * 100).rounded()))%" },
                device.muted.map { $0 ? "muted" : "unmuted" },
            ].compactMap { $0 }
            return MCPToolResult.ok(summary: "\(device.name) \(parts.joined(separator: ", ")).", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Set an output device's own volume and/or mute, as Control Center does for it. Validates the \
            deviceUID against list_audio_devices before sending the change. Fails with `unknown_device` or \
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

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
