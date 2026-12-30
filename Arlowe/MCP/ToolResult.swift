import ArloweContracts
import Foundation
import MCP

/// Helpers that turn a Swift value (or an Arlowe failure) into the two-part `CallTool.Result` shape every observe
/// tool returns: a one-line text summary alongside structured JSON content the model can parse. One place to decide
/// the error code conventions so adjust/route tools (16.8–16.9) line up with observe.
enum MCPToolResult {
    /// Standard error codes carried in `structuredContent.error.code`. Kept short so prompts can match them.
    enum ErrorCode: String, Sendable {
        /// The Arlowe Audio Router App is not running, so there's nothing to read or change.
        case arloweNotRunning = "arlowe_not_running"
        /// The call named an app (`bundleId`) that has no running audio process and no rule.
        case unknownApp = "unknown_app"
        /// The call named a device (`deviceUID`) that macOS doesn't know about.
        case unknownDevice = "unknown_device"
        /// A `volume` argument was outside 0…1.
        case invalidVolume = "invalid_volume"
        /// Changing something requires a rule to exist first (e.g. no `set_application_volume` without routing it).
        case needsRule = "needs_rule"
        /// The app plays on several devices, and the call didn't say which one (or all) to change.
        case needsDevice = "needs_device"
        /// The App answered the call, but refused it. The payload carries the App's own code/message.
        case appRefused = "arlowe_app_refused"
        /// The current MCP settings don't allow this tool's tier.
        case notAllowed = "arlowe_not_allowed"
    }

    /// Success: structured JSON content + a one-line human summary. Both are included on every success so clients
    /// that render only one of the two still get useful output.
    static func ok<Payload: Encodable>(summary: String, payload: Payload) -> CallTool.Result {
        do {
            let data = try encoder.encode(payload)
            let value = try JSONDecoder().decode(Value.self, from: data)
            let jsonText = String(decoding: data, as: UTF8.self)
            return CallTool.Result(content: [.text(summary + "\n\n" + jsonText)], structuredContent: value)
        } catch {
            return failure(.arloweNotRunning, summary: "Could not encode response: \(error)")
        }
    }

    /// Failure: `isError: true`, a single text block, and a structured `error` object the model can match on.
    static func failure(_ code: ErrorCode, summary: String, hint: String? = nil) -> CallTool.Result {
        let payload = ErrorPayload(error: .init(code: code.rawValue, message: summary, hint: hint))
        let body = (try? encoder.encode(payload)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let value = (try? JSONDecoder().decode(Value.self, from: Data(body.utf8)))
        return CallTool.Result(
            content: [.text(summary + "\n\n" + body)],
            structuredContent: value,
            isError: true
        )
    }

    /// Convenience for tools that fetch state and just need to surface the result.
    static func withState(
        _ context: MCPToolContext,
        _ body: (API.State) throws -> CallTool.Result
    ) async -> CallTool.Result {
        await withApp(context) {
            let state = try await context.appClient.fetchState()
            return try body(state)
        }
    }

    /// Wraps a body that may touch the App (fetch, put, or both), mapping `NotRunning` and `AppError` into the
    /// standard error results so adjust/route tools don't repeat the catch dance. `MCPToolFailure` is the
    /// sentinel the `require*` helpers throw to abort with a pre-made result.
    static func withApp(
        _ context: MCPToolContext,
        _ body: () async throws -> CallTool.Result
    ) async -> CallTool.Result {
        do {
            return try await body()
        } catch let failure as MCPToolFailure {
            return failure.result
        } catch is MCPAppClient.NotRunning {
            return failure(
                .arloweNotRunning,
                summary: "Arlowe Audio Router isn't running — open it and try again.",
                hint: "Ask the user to launch Arlowe (Applications → Arlowe Audio Router)."
            )
        } catch let error as MCPAppClient.AppError {
            return failure(
                .appRefused,
                summary: "Arlowe refused the change: \(error.message) (\(error.code))",
                hint: "The App's code is `\(error.code)`; status \(error.status)."
            )
        } catch {
            return failure(.arloweNotRunning, summary: "Could not reach Arlowe Audio Router: \(error)")
        }
    }

    /// Validates a `volume` argument. Returns a failure result when out of range, else `nil`.
    static func rejectInvalidVolume(_ volume: Double?) -> CallTool.Result? {
        guard let volume else { return nil }
        guard (0.0...1.0).contains(volume) else {
            return failure(
                .invalidVolume,
                summary: "volume must be between 0 and 1 inclusive (got \(volume)).",
                hint: "Scale it to 0–1 and try again, e.g. 50% → 0.5."
            )
        }
        return nil
    }

    /// Pre-flight check for volume-and-mute tools: volume in 0–1 when given, and at least one of the two must
    /// be set. Returns a failure result when either check fails, else `nil`.
    static func validateVolumeArgs(toolName: String, volume: Double?, muted: Bool?, hint: String) -> CallTool.Result? {
        if let bad = rejectInvalidVolume(volume) { return bad }
        guard volume != nil || muted != nil else {
            return failure(
                .invalidVolume,
                summary: "\(toolName) needs at least one of `volume` or `muted`.",
                hint: hint
            )
        }
        return nil
    }

    /// Looks up a device by UID on one side and throws `MCPToolFailure` with `unknown_device` when it's missing.
    /// Call from inside `withApp` so the throw turns into the right CallTool.Result.
    static func requireDevice(uid: String, side: DeviceSide, in state: API.State, hint: String? = nil) throws -> API.Device {
        guard let device = side.devices(in: state).first(where: { $0.uid == uid }) else {
            throw MCPToolFailure(result: failure(
                .unknownDevice,
                summary: "No \(side.noun) device with UID '\(uid)'.",
                hint: hint ?? "Call \(side.listToolName) to see the current UIDs."
            ))
        }
        return device
    }

    /// Either side: an output, or an input with the same UID. For tools like `rename_device` that work on
    /// combo devices. Returns the first match (output preferred so the caller can detect the side).
    static func requireKnownDevice(uid: String, in state: API.State) throws -> (device: API.Device, isOutput: Bool) {
        if let device = state.devices.first(where: { $0.uid == uid }) { return (device, true) }
        if let device = state.inputDevices.first(where: { $0.uid == uid }) { return (device, false) }
        throw MCPToolFailure(result: failure(
            .unknownDevice,
            summary: "No connected audio device with UID '\(uid)'.",
            hint: "Call list_audio_devices or list_input_devices for current UIDs."
        ))
    }

    /// For `hide_input` / `show_input`: either currently connected *or* already in `hiddenInputs` counts.
    static func requireKnownInputOrHidden(uid: String, in state: API.State) throws {
        let connected = state.inputDevices.contains { $0.uid == uid }
        let hidden = state.hiddenInputs.contains { $0.deviceUID == uid }
        guard connected || hidden else {
            throw MCPToolFailure(result: failure(
                .unknownDevice,
                summary: "No input device with UID '\(uid)'.",
                hint: "Call list_input_devices to see the current UIDs."
            ))
        }
    }

    /// Looks up the rule for a bundle id and throws `needs_rule` when there is none.
    static func requireRule(bundleID: String, in state: API.State, summary: String) throws -> API.Rule {
        guard let rule = state.rules.first(where: { $0.bundleId == bundleID }) else {
            throw MCPToolFailure(result: failure(
                .needsRule,
                summary: summary,
                hint: "Route it first (e.g. set_application_output), then retry."
            ))
        }
        return rule
    }

    /// For a volume: an app on several devices needs `deviceUID` or `allDevices`, and `deviceUID` must be one it plays
    /// on. The App refuses these too; checked here first, the answer can list the devices to choose from.
    static func requireDeviceChoice(deviceUID: String?, allDevices: Bool, rule: API.Rule) throws {
        let choices = rule.destinations.map { "'\($0.ref)' (\(LevelText.destination($0)))" }.joined(separator: ", ")
        let name = rule.appName ?? rule.bundleId
        if let deviceUID {
            guard rule.destinations.contains(where: { $0.ref == deviceUID }) else {
                throw MCPToolFailure(result: failure(
                    .unknownDevice,
                    summary: "\(name) doesn't play on '\(deviceUID)'.",
                    hint: "It plays on: \(choices)."
                ))
            }
        } else if rule.destinations.count > 1, !allDevices {
            throw MCPToolFailure(result: failure(
                .needsDevice,
                summary: "\(name) plays on \(rule.destinations.count) devices: \(choices).",
                hint: "Pass one of these as deviceUID, or allDevices: true to set them all. Ask the user if it's unclear."
            ))
        }
    }

    private struct ErrorPayload: Encodable {
        struct Error: Encodable {
            let code: String
            let message: String
            let hint: String?
        }
        let error: Error
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()
}
