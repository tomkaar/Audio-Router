import Foundation
import MCP

/// `get_audio_state`: a compact snapshot of what's playing on what (Phase 16.7). Reuses `API.State` under the hood,
/// but picks the fields the model actually needs so the result isn't a 2KB wall.
enum GetAudioStateTool {
    static let name = "get_audio_state"

    struct Payload: Encodable, Sendable {
        let defaultOutput: Device?
        let systemVolume: SystemVolume?
        let activeAudioDevice: ActiveAudioDevice?
        let playingApps: [App]

        struct Device: Encodable, Sendable { let deviceUID: String; let name: String }
        struct SystemVolume: Encodable, Sendable { let volume: Double?; let muted: Bool? }
        struct ActiveAudioDevice: Encodable, Sendable { let deviceUID: String; let name: String?; let isConnected: Bool }
        struct App: Encodable, Sendable {
            let bundleId: String
            let name: String
            /// Name of the device this app's audio is actually hitting (either its rule's destination or, with no
            /// rule, the system default).
            let output: String?
        }
    }

    static func run(context: MCPToolContext) async -> CallTool.Result {
        await MCPToolResult.withState(context) { state in
            let defaultDevice = state.devices.first { $0.isDefault }
            let payload = Payload(
                defaultOutput: defaultDevice.map { .init(deviceUID: $0.uid, name: $0.name) },
                systemVolume: state.systemVolume.map { .init(volume: $0.volume, muted: $0.muted) },
                activeAudioDevice: state.activeAudioDevice.map {
                    .init(deviceUID: $0.deviceUID, name: $0.deviceName, isConnected: $0.isConnected)
                },
                playingApps: state.apps
                    .filter { $0.isPlaying }
                    .map { app in
                        let rule = state.rules.first { $0.bundleId == app.bundleId }
                        return .init(bundleId: app.bundleId, name: app.name, output: rule?.deviceName ?? defaultDevice?.name)
                    }
            )
            let line = summary(for: payload)
            return MCPToolResult.ok(summary: line, payload: payload)
        }
    }

    private static func summary(for payload: Payload) -> String {
        var parts: [String] = []
        if let d = payload.defaultOutput { parts.append("default output: \(d.name)") }
        if payload.playingApps.isEmpty {
            parts.append("no apps playing")
        } else {
            parts.append("\(payload.playingApps.count) app\(payload.playingApps.count == 1 ? "" : "s") playing")
        }
        return parts.joined(separator: "; ")
    }

    static let tool = Tool(
        name: name,
        description: """
            Compact snapshot of Arlowe's current audio state: the system default output, system volume, the \
            active device used by the volume keys, and the apps currently playing with the device they're \
            routed to. Safe to call any time observe is allowed.
            """,
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        annotations: [.readOnly, .idempotent]
    )

    static let doc = MCPToolDoc(
        title: "Get audio state",
        category: "Overview",
        argumentExample: .object([:]),
        outputSchema: [
            "type": "object",
            "properties": [
                "defaultOutput": [
                    "type": "object",
                    "description": "The current system default output. Absent when there is none.",
                    "properties": [
                        "deviceUID": ["type": "string"],
                        "name": ["type": "string"],
                    ],
                    "required": ["deviceUID", "name"],
                ],
                "systemVolume": [
                    "type": "object",
                    "description": "The system slider's current value. Absent fields mean the device can't report them.",
                    "properties": [
                        "volume": ["type": "number"],
                        "muted": ["type": "boolean"],
                    ],
                ],
                "activeAudioDevice": [
                    "type": "object",
                    "description": "The device the volume keys control instead of the default. Absent when not set.",
                    "properties": [
                        "deviceUID": ["type": "string"],
                        "name": ["type": "string"],
                        "isConnected": ["type": "boolean"],
                    ],
                    "required": ["deviceUID", "isConnected"],
                ],
                "playingApps": [
                    "type": "array",
                    "description": "Apps currently producing audio, with the device they're hitting.",
                    "items": ["type": "object"],
                ],
            ],
            "required": ["playingApps"],
        ],
        outputExample: [
            "defaultOutput": ["deviceUID": "BuiltInSpeakerDevice", "name": "MacBook Pro Speakers"],
            "systemVolume": ["volume": 0.6, "muted": false],
            "activeAudioDevice": .null,
            "playingApps": [
                ["bundleId": "com.spotify.client", "name": "Spotify", "output": "AirPods"],
            ],
        ],
        errors: [
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so there's no state to report. Ask the user to open it."),
        ],
        usageExamples: [
            .init(
                prompt: "What's currently playing?",
                behaviour: "The MCP client calls this tool and reads `playingApps[]` for the running apps, plus `defaultOutput.name` to name the device each is hitting."
            ),
            .init(
                prompt: "Which speaker am I using?",
                behaviour: "The MCP client calls this tool and returns `defaultOutput.name` (or `activeAudioDevice.name` when the volume keys are taken by another device)."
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
