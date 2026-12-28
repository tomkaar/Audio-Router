import Foundation
import MCP

/// `set_default_output`: change the macOS system default output device (Phase 16.9). As System Settings ▸ Sound ▸
/// Output does. Validates the deviceUID against the device list before sending the change.
enum SetDefaultOutputTool {
    static let name = "set_default_output"

    struct Arguments: Decodable, Sendable {
        let deviceUID: String
    }

    struct Payload: Encodable, Sendable {
        let deviceUID: String
        let name: String
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            guard state.devices.contains(where: { $0.uid == arguments.deviceUID }) else {
                return MCPToolResult.failure(
                    .unknownDevice,
                    summary: "No output device with UID '\(arguments.deviceUID)'.",
                    hint: "Call list_audio_devices to see the current UIDs."
                )
            }
            let body = try JSONEncoder().encode(API.PutDefaultOutput(deviceUID: arguments.deviceUID))
            let responseData = try await context.appClient.put("/v1/default-output", body)
            let device = try JSONDecoder().decode(API.Device.self, from: responseData)
            return MCPToolResult.ok(
                summary: "System default output → \(device.name).",
                payload: Payload(deviceUID: device.uid, name: device.name)
            )
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Change the macOS system default output device, as System Settings ▸ Sound ▸ Output does. \
            Validates the deviceUID against list_audio_devices first. Rules that follow the system default \
            move with this change.
            """,
        inputSchema: [
            "type": "object",
            "properties": ["deviceUID": ["type": "string", "description": "A device UID from list_audio_devices."]],
            "required": ["deviceUID"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Set default output",
        category: "Devices",
        argumentExample: [
            "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "deviceUID": ["type": "string"],
                "name": ["type": "string"],
            ],
            "required": ["deviceUID", "name"],
        ],
        outputExample: [
            "deviceUID": "AppleUSBAudioEngine:Apple, Inc.:EarPods:JX3QK72GHF:1",
            "name": "EarPods",
        ],
        errors: [
            .init(.unknownDevice,
                  title: "Unknown device",
                  description: "No output device with that UID is listed in `list_audio_devices`. Validate with that tool first."),
            .init(.appRefused,
                  title: "Default-change refused",
                  description: "The App rejected the change — the device may have been unplugged between the check and the call. The hint carries the App's own code."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running."),
        ],
        usageExamples: [
            .init(
                prompt: "Switch my default output to the EarPods.",
                behaviour: "The MCP client calls `list_audio_devices`, finds the EarPods UID, and calls this tool — the macOS system default (and any rule that follows it) moves with the change."
            ),
            .init(
                prompt: "Play everything on the desk speakers.",
                behaviour: "The MCP client finds the desk speakers' UID and calls this tool with it, making them the default for all apps that follow the system default."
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
