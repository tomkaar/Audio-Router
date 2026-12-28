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

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
