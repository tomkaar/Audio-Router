import ArloweContracts
import Foundation
import MCP

/// What the MCP tools need to know about each side.
extension DeviceSide {
    var noun: String {
        switch self {
        case .output: "output"
        case .input: "input"
        }
    }

    /// Outputs have a volume; inputs have a gain.
    var levelNoun: String {
        switch self {
        case .output: "volume"
        case .input: "gain"
        }
    }

    var listToolName: String {
        switch self {
        case .output: ListAudioDevicesTool.name
        case .input: ListInputDevicesTool.name
        }
    }

    func devices(in state: API.State) -> [API.Device] {
        switch self {
        case .output: state.devices
        case .input: state.inputDevices
        }
    }

    func volumePath(uid: String) -> String {
        switch self {
        case .output: "/v1/devices/\(percentEncode(uid))/volume"
        case .input: "/v1/input-devices/\(percentEncode(uid))/volume"
        }
    }
}

/// The behaviour shared by tools that exist once per `DeviceSide`. Each tool keeps its own schema and docs.
enum DeviceTools {
    struct VolumeArguments: Decodable, Sendable {
        let deviceUID: String
        let volume: Double?
        let muted: Bool?
    }

    struct VolumePayload: Encodable, Sendable {
        let deviceUID: String
        let name: String
        let volume: Double?
        let muted: Bool?
    }

    static func setVolume(
        side: DeviceSide, toolName: String, context: MCPToolContext, arguments: VolumeArguments
    ) async -> CallTool.Result {
        if let bad = MCPToolResult.validateVolumeArgs(
            toolName: toolName, volume: arguments.volume, muted: arguments.muted,
            hint: "Pass `{\"deviceUID\":\"…\",\"volume\": 0.5}`, add `muted`, or both."
        ) { return bad }
        return await MCPToolResult.withApp(context) {
            let state = try await context.appClient.fetchState()
            _ = try MCPToolResult.requireDevice(uid: arguments.deviceUID, side: side, in: state)
            let path = side.volumePath(uid: arguments.deviceUID)
            let device: API.Device = switch side {
            case .output:
                try await context.appClient.putAndDecode(path, body: outputVolume(arguments.volume, muted: arguments.muted))
            case .input:  // a new gain never unmutes a mic
                try await context.appClient.putAndDecode(path, body: API.PutVolume(volume: arguments.volume, muted: arguments.muted))
            }
            let parts = [
                device.volume.map { "\(side.levelNoun) \(Int(($0 * 100).rounded()))%" },
                device.muted.map { $0 ? "muted" : "unmuted" },
            ].compactMap { $0 }
            return MCPToolResult.ok(
                summary: "\(device.name) \(parts.joined(separator: ", ")).",
                payload: VolumePayload(deviceUID: device.uid, name: device.name, volume: device.volume, muted: device.muted)
            )
        }
    }

    /// An output's new level. A volume should be heard, so it also unmutes, unless the call says what the mute should be.
    static func outputVolume(_ volume: Double?, muted: Bool?) -> API.PutOutputVolume {
        API.PutOutputVolume(volume: volume, muted: muted, unmute: volume != nil && muted == nil ? true : nil)
    }

    struct ListPayload: Encodable, Sendable {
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

    static func list(side: DeviceSide, context: MCPToolContext) async -> CallTool.Result {
        await MCPToolResult.withState(context) { state in
            let devices = side.devices(in: state).map { d in
                ListPayload.Device(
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
            let line = "\(devices.count) \(side.noun) device\(devices.count == 1 ? "" : "s"); default: \(defaultName)."
            return MCPToolResult.ok(summary: line, payload: ListPayload(devices: devices))
        }
    }

    struct DefaultArguments: Decodable, Sendable {
        let deviceUID: String
    }

    struct DefaultPayload: Encodable, Sendable {
        let deviceUID: String
        let name: String
    }

    static func setDefault(
        side: DeviceSide, context: MCPToolContext, arguments: DefaultArguments
    ) async -> CallTool.Result {
        await MCPToolResult.withApp(context) {
            let uid = arguments.deviceUID
            let state = try await context.appClient.fetchState()
            _ = try MCPToolResult.requireDevice(uid: uid, side: side, in: state)
            let device: API.Device = switch side {
            case .output:
                try await context.appClient.putAndDecode("/v1/default-output", body: API.PutDefaultOutput(deviceUID: uid))
            case .input:
                try await context.appClient.putAndDecode("/v1/default-input", body: API.PutDefaultInput(deviceUID: uid))
            }
            return MCPToolResult.ok(
                summary: "System default \(side.noun) → \(device.name).",
                payload: DefaultPayload(deviceUID: device.uid, name: device.name)
            )
        }
    }
}
