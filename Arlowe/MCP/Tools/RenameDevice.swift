import Foundation
import MCP

/// `rename_device`: give a connected audio device a custom name, or reset it to macOS's. Works for either side —
/// a device with a mic and a speaker has one name for both, so renaming either renames the other. Omit `name` (or
/// pass null) to reset to macOS's name.
enum RenameDeviceTool {
    static let name = "rename_device"

    struct Arguments: Decodable, Sendable {
        let deviceUID: String
        let name: String?
    }

    struct Payload: Encodable, Sendable {
        let deviceUID: String
        let name: String
        let systemName: String
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            let output = state.devices.first { $0.uid == arguments.deviceUID }
            let input = state.inputDevices.first { $0.uid == arguments.deviceUID }
            guard let known = output ?? input else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No connected audio device with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_audio_devices or list_input_devices for current UIDs."
                )
            }
            let path = "/v1/devices/\(percentEncode(arguments.deviceUID))/name"
            let device: API.Device
            if let name = arguments.name {
                let body = try JSONEncoder().encode(API.PutDeviceName(name: name))
                let data = try await context.appClient.put(path, body)
                device = try JSONDecoder().decode(API.Device.self, from: data)
            } else {
                try await context.appClient.delete(path)
                device = known  // DELETE answers 204; report the known device.
            }
            let noun = output != nil ? "device" : "input"
            let line: String
            if arguments.name == nil || arguments.name?.isEmpty == true {
                line = "Reset \(noun) \(arguments.deviceUID) to macOS's name (\(device.systemName))."
            } else {
                line = "Renamed \(noun) to \(device.name)."
            }
            return MCPToolResult.ok(
                summary: line,
                payload: Payload(deviceUID: device.uid, name: device.name, systemName: device.systemName)
            )
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Give a connected audio device a custom name (output or input — a device with both sides has one \
            name for both, so renaming either side renames the other). Omit `name` (or pass null) to reset \
            to macOS's name. Validates the deviceUID against list_audio_devices and list_input_devices; the \
            App enforces a 100-character maximum on the new name.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string", "description": "A device UID from list_audio_devices or list_input_devices."],
                "name": [
                    "type": ["string", "null"],
                    "description": "The new name, up to 100 characters. Omit or null to reset to macOS's name.",
                ],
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
