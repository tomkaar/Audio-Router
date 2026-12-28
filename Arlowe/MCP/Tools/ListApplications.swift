import Foundation
import MCP

/// `list_applications`: every app that currently has an audio process (playing or not), plus any rule each one has
/// in Arlowe. The model uses this to find the `bundleId` for an adjust/route call.
enum ListApplicationsTool {
    static let name = "list_applications"

    struct Payload: Encodable, Sendable {
        let applications: [Application]

        struct Application: Encodable, Sendable {
            let bundleId: String
            let name: String
            let isPlaying: Bool
            /// The rule's destination (user-facing device name), if a rule exists. Absent when the app has no rule
            /// and follows the system default.
            let ruleDeviceName: String?
            /// Rule status: `active` | `waiting-for-app` | `device-missing` | `no-permission` | `error` | `pending`.
            /// Absent when the app has no rule.
            let ruleStatus: String?
        }
    }

    static func run(context: MCPToolContext) async -> CallTool.Result {
        await MCPToolResult.withState(context) { state in
            let rulesById = Dictionary(uniqueKeysWithValues: state.rules.map { ($0.bundleId, $0) })
            let apps = state.apps.map { app -> Payload.Application in
                let rule = rulesById[app.bundleId]
                return .init(
                    bundleId: app.bundleId,
                    name: app.name,
                    isPlaying: app.isPlaying,
                    ruleDeviceName: rule?.deviceName,
                    ruleStatus: rule?.status
                )
            }
            let playingCount = apps.filter(\.isPlaying).count
            let line = "\(apps.count) app\(apps.count == 1 ? "" : "s") with audio (\(playingCount) playing)."
            return MCPToolResult.ok(summary: line, payload: Payload(applications: apps))
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            List every app that currently has an audio process in Arlowe, with its bundle id, whether it's \
            playing right now, and any rule Arlowe has for it. Use this to find the bundle id for a later \
            adjust or route call.
            """,
        inputSchema: ["type": "object", "properties": [:], "additionalProperties": false],
        annotations: [.readOnly, .idempotent]
    )

    static let doc = MCPToolDoc(
        title: "List applications",
        category: "Apps",
        argumentExample: .object([:]),
        outputSchema: [
            "type": "object",
            "properties": [
                "applications": [
                    "type": "array",
                    "description": "Every app with an audio process right now, plus any Arlowe rule it has.",
                    "items": [
                        "type": "object",
                        "properties": [
                            "bundleId": ["type": "string"],
                            "name": ["type": "string"],
                            "isPlaying": ["type": "boolean"],
                            "ruleDeviceName": ["type": "string", "description": "The destination name from the rule. Absent when the app has no rule."],
                            "ruleStatus": ["type": "string", "description": "One of `active`, `waiting-for-app`, `device-missing`, `no-permission`, `error`, `pending`. Absent when the app has no rule."],
                        ],
                        "required": ["bundleId", "name", "isPlaying"],
                    ],
                ],
            ],
            "required": ["applications"],
        ],
        outputExample: [
            "applications": [
                [
                    "bundleId": "com.spotify.client",
                    "name": "Spotify",
                    "isPlaying": true,
                    "ruleDeviceName": "AirPods",
                    "ruleStatus": "active",
                ],
                [
                    "bundleId": "com.apple.Safari",
                    "name": "Safari",
                    "isPlaying": false,
                ],
            ],
        ],
        errors: [
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so the app list can't be read."),
        ],
        usageExamples: [
            .init(
                prompt: "What apps are playing audio right now?",
                behaviour: "The MCP client calls this tool and filters `applications[]` where `isPlaying` is true, then reports each app's name + its rule's destination (or the system default)."
            ),
            .init(
                prompt: "What's Spotify's bundle id?",
                behaviour: "The MCP client calls this tool and looks up the entry whose `name` matches Spotify — typical before an adjust or route call that needs a bundle id."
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
