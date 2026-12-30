import ArloweContracts
import Foundation
import MCP

/// `set_application_volume`: change one app's volume, and unmute it (Phase 16.8). Requires an existing rule — without
/// one the app plays untapped on the system default, with no Arlowe volume to change. The model should then call
/// a route tool first (or ask the user to); this tool refuses with `needs_rule` so the model can detect that.
enum SetApplicationVolumeTool {
    static let name = "set_application_volume"

    struct Arguments: Decodable, Sendable {
        let bundleId: String
        let volume: Double
        /// One of the devices the app plays on, or `"default"`; needed (or `allDevices`) when there are several.
        let deviceUID: String?
        let allDevices: Bool?

        init(bundleId: String, volume: Double, deviceUID: String? = nil, allDevices: Bool? = nil) {
            self.bundleId = bundleId
            self.volume = volume
            self.deviceUID = deviceUID
            self.allDevices = allDevices
        }
    }

    struct Payload: Encodable, Sendable {
        let bundleId: String
        let name: String?
        let volume: Double
        let muted: Bool
        let deviceName: String?
    }

    static func run(context: MCPToolContext, arguments: Arguments) async -> CallTool.Result {
        if let bad = MCPToolResult.rejectInvalidVolume(arguments.volume) { return bad }
        return await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            let current = try MCPToolResult.requireRule(
                bundleID: arguments.bundleId, in: state,
                summary: "'\(arguments.bundleId)' has no rule in Arlowe, so there's no volume to change."
            )
            try MCPToolResult.requireDeviceChoice(deviceUID: arguments.deviceUID, allDevices: arguments.allDevices ?? false, rule: current)
            let rule: API.Rule = try await context.appClient.putAndDecode(
                "/v1/rules/\(percentEncode(arguments.bundleId))/volume",
                body: API.PutAppVolume(volume: arguments.volume, device: arguments.deviceUID, allDevices: arguments.allDevices, createRule: nil)
            )
            // Report the device that changed: with `deviceUID` it may not be the rule's main one.
            let changed = arguments.deviceUID.flatMap { uid in rule.destinations.first { $0.ref == uid } }
            let payload = Payload(bundleId: rule.bundleId, name: rule.appName, volume: changed?.volume ?? rule.volume,
                                  muted: changed?.muted ?? rule.muted, deviceName: changed?.deviceName ?? rule.deviceName)
            let place = changed.map { " on \(LevelText.destinationName($0))" } ?? (rule.destinations.count > 1 ? " on every device" : "")
            return MCPToolResult.ok(summary: "\(rule.appName ?? rule.bundleId) volume → \(LevelText.percent(payload.volume))\(place).", payload: payload)
        }
    }

    static let tool = Tool(
        name: name,
        description: """
            Set one app's volume, 0–1, and unmute it. Requires a rule to exist. Perceptual (0.5 sounds about \
            half as loud). For an app on several devices, pass `deviceUID` for one of them or `allDevices` for \
            all; without either it fails with `needs_device` and lists them. Fails with `needs_rule` when the app \
            has no rule and `invalid_volume` when out of range.
            """,
        inputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string", "description": "The app's bundle id."],
                "volume": ["type": "number", "minimum": 0, "maximum": 1, "description": "Volume, 0–1."],
                "deviceUID": ["type": "string", "description": "Only on this one of the app's devices: its UID, or the literal 'default' if the rule follows the system default. Not with allDevices."],
                "allDevices": ["type": "boolean", "description": "true to set it on every device the app plays on."],
            ],
            "required": ["bundleId", "volume"],
            "additionalProperties": false,
        ],
        annotations: [.idempotent, .nonDestructive]
    )

    static let doc = MCPToolDoc(
        title: "Set application volume",
        category: "Apps",
        argumentExample: [
            "bundleId": "com.spotify.client",
            "volume": 0.5,
        ],
        outputSchema: [
            "type": "object",
            "properties": [
                "bundleId": ["type": "string", "description": "The app's bundle id."],
                "name": ["type": "string", "description": "The app's display name (as remembered in the rule)."],
                "volume": ["type": "number", "description": "The new volume, 0–1."],
                "muted": ["type": "boolean", "description": "Always false after this call: setting a volume unmutes."],
                "deviceName": ["type": "string", "description": "The device that changed, as the panel labels it. With allDevices, the main one."],
            ],
            "required": ["bundleId", "volume", "muted"],
        ],
        outputExample: [
            "bundleId": "com.spotify.client",
            "name": "Spotify",
            "volume": 0.5,
            "muted": false,
            "deviceName": "AirPods",
        ],
        errors: [
            .init(.needsRule,
                  title: "No rule for app",
                  description: "The app has no Arlowe rule, so it plays untapped on the system default and there is no rule volume to change. Route it first (`set_application_output` or the panel's Route an App) and retry."),
            .init(.invalidVolume,
                  title: "Invalid volume",
                  description: "The `volume` argument was outside 0–1. Scale percentages to the 0–1 range first (50% → 0.5)."),
            .init(.needsDevice,
                  title: "Several devices",
                  description: "The app plays on several devices, and the call didn't say which. The message lists them: pass one as `deviceUID`, or `allDevices: true`."),
            .init(.unknownDevice,
                  title: "Not one of its devices",
                  description: "The app doesn't play on the given `deviceUID`. The hint lists the devices it does play on."),
            .init(.arloweNotRunning,
                  title: "Arlowe not running",
                  description: "The Arlowe Audio Router helper isn't running, so no change can be made. Ask the user to open Arlowe and retry."),
        ],
        usageExamples: [
            .init(
                prompt: "Set Spotify's volume to 50%.",
                behaviour: "The MCP client scales 50% to 0.5 and calls this tool, adjusting Spotify's rule independently of the system volume."
            ),
            .init(
                prompt: "Make Discord quieter.",
                behaviour: "The MCP client reads Discord's current rule volume via `get_application`, picks a lower value (e.g. 0.3), and calls this tool with it."
            ),
        ]
    )
}

/// Percent-encode a path segment conservatively (a bundle id contains dots only, but the path receives it verbatim).
func percentEncode(_ segment: String) -> String {
    segment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? segment
}
