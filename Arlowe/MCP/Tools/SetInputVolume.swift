import Foundation
import MCP

/// `set_input_volume`: a specific input device's own gain or mute. Mirrors `set_device_volume` for the input side,
/// as System Settings ▸ Sound ▸ Input does. Validates the `deviceUID` against the current input list so
/// `unknown_device` is reported before the App sees the call.
enum SetInputVolumeTool {
    static let name = "set_input_volume"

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
                summary: "set_input_volume needs at least one of `volume` or `muted`.",
                hint: "Pass `{\"deviceUID\":\"…\",\"volume\": 0.5}`, add `muted`, or both."
            )
        }
        return await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard state.inputDevices.contains(where: { $0.uid == arguments.deviceUID }) else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No input device with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_input_devices to see the current UIDs."
                )
            }
            let body = try JSONEncoder().encode(API.PutVolume(volume: arguments.volume, muted: arguments.muted))
            let responseData = try await context.appClient.put("/v1/input-devices/\(percentEncode(arguments.deviceUID))/volume", body)
            let device = try JSONDecoder().decode(API.Device.self, from: responseData)
            let payload = Payload(deviceUID: device.uid, name: device.name, volume: device.volume, muted: device.muted)
            let parts = [
                device.volume.map { "gain \(Int(($0 * 100).rounded()))%" },
                device.muted.map { $0 ? "muted" : "unmuted" },
            ].compactMap { $0 }
            return MCPToolResult.ok(summary: "\(device.name) \(parts.joined(separator: ", ")).", payload: payload)
        }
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

    static func register(on server: Server, live: MCPLiveContext) async -> Server.ToolRegistration {
        return await server.addTool(tool, arguments: Arguments.self) { args, _ in
            if let revoked = live.tierGuard(for: name) { return revoked }
            return await run(context: live.current, arguments: args)
        }
    }
}
