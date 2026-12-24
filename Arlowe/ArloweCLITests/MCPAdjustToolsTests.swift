import Foundation
import MCP
import Testing
@testable import arlowe_cli

/// Adjust-tier MCP tools (Phase 16.8). Each tool is driven through `run(context:arguments:)` with a fake
/// `MCPAppClient` that captures the PUT call for assertion.
struct MCPAdjustToolsTests {

    // MARK: - Fake client plumbing

    /// Records every `put` call. `put` returns the pre-baked `responseBody` the test supplies, or raises the given
    /// error.
    final class FakePut: @unchecked Sendable {
        struct Call: Equatable { let path: String; let body: Data }
        var calls: [Call] = []
        var responseBody: Data = Data("{}".utf8)
        var error: Error?
    }

    private static func rule(bundleId: String, deviceName: String = "Speakers", volume: Double = 1.0, muted: Bool = false) -> API.Rule {
        API.Rule(
            bundleId: bundleId, appName: bundleId, deviceUID: "uid-\(bundleId)",
            followsSystemDefault: false, deviceName: deviceName,
            volume: volume, muted: muted, status: "active", error: nil,
            destinations: []
        )
    }

    private static func device(uid: String, name: String, isDefault: Bool = false) -> API.Device {
        API.Device(uid: uid, name: name, systemName: name, transport: "built-in", isDefault: isDefault, volume: 0.5, muted: false, isHidden: false)
    }

    private static func state(rules: [API.Rule] = [], devices: [API.Device] = []) -> API.State {
        API.State(
            version: "0.1.0", permission: "granted", devices: devices, apps: [],
            rules: rules, systemVolume: devices.first { $0.isDefault }.map {
                API.SystemVolume(deviceUID: $0.uid, deviceName: $0.name, volume: 0.6, muted: false)
            }, activeAudioDevice: nil, hiddenDevices: [],
            settings: API.Settings(showVolumeHUD: false, volumeHUDPosition: .topRight, mcp: MCPSettings(enabled: true, adjust: true)),
            inputDevices: [], hiddenInputs: [], browserSessions: []
        )
    }

    private static func context(state baseState: API.State, fake: FakePut) -> MCPToolContext {
        MCPToolContext(
            settings: baseState.settings.mcp,
            appClient: MCPAppClient(
                fetchState: { baseState },
                put: { path, body in
                    fake.calls.append(.init(path: path, body: body))
                    if let error = fake.error { throw error }
                    return fake.responseBody
                }
            )
        )
    }

    private func text(of content: Tool.Content) -> String {
        if case .text(let s, _, _) = content { return s }
        return ""
    }

    // MARK: - set_application_volume

    @Test func setApplicationVolumeSendsPutAndReturnsNewLevel() async throws {
        let fake = FakePut()
        let rule = Self.rule(bundleId: "a", volume: 0.5)
        fake.responseBody = try JSONEncoder().encode(rule)
        let state = Self.state(rules: [rule])
        let ctx = Self.context(state: state, fake: fake)

        let result = await SetApplicationVolumeTool.run(
            context: ctx, arguments: .init(bundleId: "a", volume: 0.5))

        #expect(!result.isError)
        #expect(fake.calls.count == 1)
        #expect(fake.calls[0].path == "/v1/rules/a")
        #expect(text(of: result.content[0]).contains("volume → 50%"))
    }

    @Test func setApplicationVolumeRejectsOutOfRange() async {
        let fake = FakePut()
        let state = Self.state(rules: [Self.rule(bundleId: "a")])
        let ctx = Self.context(state: state, fake: fake)

        let low = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: -0.1))
        #expect(low.isError)
        #expect(text(of: low.content[0]).contains(MCPToolResult.ErrorCode.invalidVolume.rawValue))

        let high = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: 1.1))
        #expect(high.isError)

        #expect(fake.calls.isEmpty) // never reached the App
    }

    @Test func setApplicationVolumeFailsWithNeedsRuleWhenAppHasNoRule() async {
        let fake = FakePut()
        let state = Self.state(rules: [])
        let ctx = Self.context(state: state, fake: fake)

        let result = await SetApplicationVolumeTool.run(
            context: ctx, arguments: .init(bundleId: "com.unknown", volume: 0.5))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.needsRule.rawValue))
        #expect(fake.calls.isEmpty)
    }

    @Test func setApplicationVolumeReturnsNotRunningWhenAppIsDown() async {
        let state = Self.state(rules: [Self.rule(bundleId: "a")])
        let ctx = MCPToolContext(
            settings: state.settings.mcp,
            appClient: MCPAppClient(
                fetchState: { throw MCPAppClient.NotRunning() },
                put: { _, _ in throw MCPAppClient.NotRunning() }
            )
        )
        let result = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: 0.5))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.arloweNotRunning.rawValue))
    }

    // MARK: - set_application_mute

    @Test func setApplicationMuteSendsPut() async throws {
        let fake = FakePut()
        let rule = Self.rule(bundleId: "a", muted: true)
        fake.responseBody = try JSONEncoder().encode(rule)
        let ctx = Self.context(state: Self.state(rules: [Self.rule(bundleId: "a")]), fake: fake)

        let result = await SetApplicationMuteTool.run(context: ctx, arguments: .init(bundleId: "a", muted: true))

        #expect(!result.isError)
        #expect(text(of: result.content[0]).contains("muted"))
        #expect(fake.calls.count == 1)
    }

    // MARK: - set_system_volume

    @Test func setSystemVolumeSendsPut() async throws {
        let fake = FakePut()
        let sv = API.SystemVolume(deviceUID: "u1", deviceName: "Speakers", volume: 0.5, muted: false)
        fake.responseBody = try JSONEncoder().encode(sv)
        let ctx = Self.context(state: Self.state(), fake: fake)

        let result = await SetSystemVolumeTool.run(context: ctx, arguments: .init(volume: 0.5, muted: nil))

        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/system-volume")
        let summary = text(of: result.content[0])
        #expect(summary.contains("volume 50%"))
        #expect(summary.contains("Speakers"))
    }

    @Test func setSystemVolumeRequiresAtLeastOneField() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(), fake: fake)
        let result = await SetSystemVolumeTool.run(context: ctx, arguments: .init(volume: nil, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.invalidVolume.rawValue))
        #expect(fake.calls.isEmpty)
    }

    @Test func setSystemVolumeSurfacesAppError() async {
        let fake = FakePut()
        fake.error = MCPAppClient.AppError(status: 400, code: "invalid_body", message: "Volume missing")
        let ctx = Self.context(state: Self.state(), fake: fake)

        let result = await SetSystemVolumeTool.run(context: ctx, arguments: .init(volume: 0.5, muted: nil))
        #expect(result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains(MCPToolResult.ErrorCode.appRefused.rawValue))
        #expect(text.contains("invalid_body"))
    }

    // MARK: - set_device_volume

    @Test func setDeviceVolumeSendsPutAgainstValidatedUID() async throws {
        let fake = FakePut()
        let device = Self.device(uid: "u1", name: "Speakers", isDefault: true)
        fake.responseBody = try JSONEncoder().encode(device)
        let ctx = Self.context(state: Self.state(devices: [device]), fake: fake)

        let result = await SetDeviceVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "u1", volume: 0.7, muted: nil))

        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/devices/u1/volume")
    }

    @Test func setDeviceVolumeRejectsUnknownDeviceBeforeTouchingApp() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await SetDeviceVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "nope", volume: 0.5, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(fake.calls.isEmpty)
    }

    @Test func setDeviceVolumeRequiresVolumeOrMuted() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await SetDeviceVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "u1", volume: nil, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.invalidVolume.rawValue))
    }
}
