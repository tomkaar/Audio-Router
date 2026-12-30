import ArloweContracts
import Foundation
import MCP
import Testing
@testable import arlowe_cli

/// Adjust-tier MCP tools (Phase 16.8). Each tool is driven through `run(context:arguments:)` with a fake
/// `MCPAppClient` that captures the PUT call for assertion.
struct MCPAdjustToolsTests {

    // MARK: - Fake client plumbing

    /// Records every `put` and `delete` call. `put` returns the pre-baked `responseBody` the test supplies, or
    /// raises the given error.
    final class FakePut: @unchecked Sendable {
        struct Call: Equatable { let path: String; let body: Data }
        struct Delete: Equatable { let path: String }
        var calls: [Call] = []
        var deletes: [Delete] = []
        var responseBody: Data = Data("{}".utf8)
        var error: Error?
        var deleteError: Error?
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

    private static func state(
        rules: [API.Rule] = [],
        devices: [API.Device] = [],
        inputDevices: [API.Device] = [],
        hiddenInputs: [API.HiddenDevice] = []
    ) -> API.State {
        API.State(
            version: "0.1.0", permission: "granted", devices: devices, apps: [],
            rules: rules, systemVolume: devices.first { $0.isDefault }.map {
                API.SystemVolume(deviceUID: $0.uid, deviceName: $0.name, volume: 0.6, muted: false)
            }, activeAudioDevice: nil, hiddenDevices: [],
            settings: API.Settings(showVolumeHUD: false, volumeHUDPosition: .topRight, mcp: MCPSettings(enabled: true, adjust: true)),
            inputDevices: inputDevices, hiddenInputs: hiddenInputs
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
                },
                delete: { path in
                    fake.deletes.append(.init(path: path))
                    if let error = fake.deleteError { throw error }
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
        #expect(fake.calls[0].path == "/v1/rules/a/volume")
        #expect(try JSONDecoder().decode(API.PutAppVolume.self, from: fake.calls[0].body)
            == API.PutAppVolume(volume: 0.5, device: nil, allDevices: nil, createRule: nil))
        #expect(text(of: result.content[0]).contains("volume → 50%"))
    }

    private static let twoDevices = API.Rule.fixture("a", appName: "Spotify", destinations: [
        .fixture("AirPods Pro", uid: "pods", volume: 0.8), .fixture("Desk Speakers", uid: "desk", volume: 0.4),
    ])

    /// Never guesses: the answer lists the devices, so the model can pick one or ask.
    @Test func setApplicationVolumeOnSeveralDevicesNeedsToKnowWhich() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(rules: [Self.twoDevices]), fake: fake)

        let refused = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: 0.5))
        #expect(refused.isError)
        let message = text(of: refused.content[0])
        #expect(message.contains(MCPToolResult.ErrorCode.needsDevice.rawValue))
        #expect(message.contains("'pods' (AirPods Pro 80%), 'desk' (Desk Speakers 40%)"))

        let elsewhere = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: 0.5, deviceUID: "tv"))
        #expect(elsewhere.isError)
        #expect(text(of: elsewhere.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(fake.calls.isEmpty)
    }

    @Test func setApplicationVolumeOnOneOrEveryDevice() async throws {
        let fake = FakePut()
        fake.responseBody = try JSONEncoder().encode(API.Rule.fixture("a", appName: "Spotify", destinations: [
            .fixture("AirPods Pro", uid: "pods", volume: 0.8), .fixture("Desk Speakers", uid: "desk", volume: 0.5),
        ]))
        let ctx = Self.context(state: Self.state(rules: [Self.twoDevices]), fake: fake)

        // Reports the device that changed, not the main one.
        let one = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: 0.5, deviceUID: "desk"))
        #expect(text(of: one.content[0]).contains("Spotify volume → 50% on Desk Speakers."))
        let every = await SetApplicationVolumeTool.run(context: ctx, arguments: .init(bundleId: "a", volume: 0.8, allDevices: true))
        #expect(text(of: every.content[0]).contains("on every device"))

        let sent = try fake.calls.map { try JSONDecoder().decode(API.PutAppVolume.self, from: $0.body) }
        #expect(sent == [API.PutAppVolume(volume: 0.5, device: "desk", allDevices: nil, createRule: nil),
                         API.PutAppVolume(volume: 0.8, device: nil, allDevices: true, createRule: nil)])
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
        // The app's own "mute everywhere", not the rule's main device only.
        #expect(fake.calls.first?.path == "/v1/rules/a/mute")
        let sent = try JSONDecoder().decode(API.PutAppMute.self, from: try #require(fake.calls.first?.body))
        #expect(sent == API.PutAppMute(muted: true, createRule: nil))
    }

    /// Muting never creates a rule here: that would be routing, which has its own permission.
    @Test func setApplicationMuteNeedsARule() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(), fake: fake)
        let result = await SetApplicationMuteTool.run(context: ctx, arguments: .init(bundleId: "a", muted: true))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.needsRule.rawValue))
        #expect(fake.calls.isEmpty)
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
        #expect(try sentOutputVolume(fake) == API.PutOutputVolume(volume: 0.7, unmute: true))
        #expect(text(of: result.content[0]).hasPrefix("Speakers volume 50%, unmuted.")) // from the device fixture (0.5)
    }

    private func sentOutputVolume(_ fake: FakePut) throws -> API.PutOutputVolume {
        try JSONDecoder().decode(API.PutOutputVolume.self, from: try #require(fake.calls.last).body)
    }

    /// A volume also unmutes, unless the call says what the mute should be; muting alone sends no `unmute`.
    @Test func anOutputVolumeUnmutesUnlessToldOtherwise() async throws {
        let fake = FakePut()
        let device = Self.device(uid: "u1", name: "Speakers", isDefault: true)
        let ctx = Self.context(state: Self.state(devices: [device]), fake: fake)

        _ = await SetSystemVolumeTool.run(context: ctx, arguments: .init(volume: 0.5, muted: nil))
        #expect(try sentOutputVolume(fake) == API.PutOutputVolume(volume: 0.5, unmute: true))
        _ = await SetSystemVolumeTool.run(context: ctx, arguments: .init(volume: 0.5, muted: true))
        #expect(try sentOutputVolume(fake) == API.PutOutputVolume(volume: 0.5, muted: true))
        _ = await SetDeviceVolumeTool.run(context: ctx, arguments: .init(deviceUID: "u1", volume: nil, muted: true))
        #expect(try sentOutputVolume(fake) == API.PutOutputVolume(muted: true))
    }

    @Test func setDeviceVolumeRejectsUnknownDeviceBeforeTouchingApp() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await SetDeviceVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "nope", volume: 0.5, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(text(of: result.content[0]).contains("No output device with UID 'nope'."))
        #expect(text(of: result.content[0]).contains("list_audio_devices"))
        #expect(fake.calls.isEmpty)
    }

    @Test func setDeviceVolumeRequiresVolumeOrMuted() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await SetDeviceVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "u1", volume: nil, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains("set_device_volume needs at least one"))
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.invalidVolume.rawValue))
    }

    // MARK: - set_input_volume

    @Test func setInputVolumeSendsPutAgainstValidatedUID() async throws {
        let fake = FakePut()
        let input = Self.device(uid: "i1", name: "MacBook Microphone")
        fake.responseBody = try JSONEncoder().encode(input)
        let ctx = Self.context(state: Self.state(inputDevices: [input]), fake: fake)

        let result = await SetInputVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "i1", volume: 0.7, muted: nil))

        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/input-devices/i1/volume")
        #expect(String(decoding: fake.calls[0].body, as: UTF8.self) == "{\"volume\":0.7}")
        #expect(text(of: result.content[0]).contains("gain 50%")) // from the device fixture (0.5)
    }

    @Test func setInputVolumePercentEncodesTheUID() async throws {
        let fake = FakePut()
        let input = API.Device(uid: "AppleUSBAudio:Shure, Inc.:MV7:1", name: "MV7",
                               systemName: "MV7", transport: "usb", isDefault: false,
                               volume: 0.5, muted: false, isHidden: false)
        fake.responseBody = try JSONEncoder().encode(input)
        let ctx = Self.context(state: Self.state(inputDevices: [input]), fake: fake)

        _ = await SetInputVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: input.uid, volume: 0.6, muted: nil))

        #expect(fake.calls[0].path.contains("/v1/input-devices/"))
        #expect(fake.calls[0].path.hasSuffix("/volume"))
        #expect(!fake.calls[0].path.contains(" ")) // spaces encoded
        #expect(fake.calls[0].path.contains("%20"))
    }

    @Test func setInputVolumeRejectsUnknownDeviceBeforeTouchingApp() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(inputDevices: [Self.device(uid: "i1", name: "Mic")]), fake: fake)

        let result = await SetInputVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "nope", volume: 0.5, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(text(of: result.content[0]).contains("No input device with UID 'nope'."))
        #expect(text(of: result.content[0]).contains("list_input_devices"))
        #expect(fake.calls.isEmpty)
    }

    @Test func setInputVolumeRequiresVolumeOrMuted() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(inputDevices: [Self.device(uid: "i1", name: "Mic")]), fake: fake)

        let result = await SetInputVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "i1", volume: nil, muted: nil))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains("set_input_volume needs at least one"))
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.invalidVolume.rawValue))
    }

    @Test func setInputVolumeRejectsOutOfRange() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(inputDevices: [Self.device(uid: "i1", name: "Mic")]), fake: fake)

        let result = await SetInputVolumeTool.run(
            context: ctx, arguments: .init(deviceUID: "i1", volume: 1.2, muted: nil))
        #expect(result.isError)
        #expect(fake.calls.isEmpty)
    }

    // MARK: - hide_input

    @Test func hideInputPutsAgainstHiddenInputsPath() async throws {
        let fake = FakePut()
        let input = Self.device(uid: "i1", name: "USB Mic")
        fake.responseBody = try JSONEncoder().encode(
            API.HiddenDevice(deviceUID: "i1", deviceName: "USB Mic", isConnected: true))
        let ctx = Self.context(state: Self.state(inputDevices: [input]), fake: fake)

        let result = await HideInputTool.run(context: ctx, arguments: .init(deviceUID: "i1"))

        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/hidden-inputs/i1")
        #expect(fake.calls[0].body.isEmpty)
        let text = text(of: result.content[0])
        #expect(text.contains("Hid input USB Mic"))
    }

    @Test func hideInputAcceptsAlreadyHiddenUID() async throws {
        let fake = FakePut()
        let hidden = API.HiddenDevice(deviceUID: "i2", deviceName: "Old Mic", isConnected: false)
        fake.responseBody = try JSONEncoder().encode(hidden)
        let ctx = Self.context(state: Self.state(hiddenInputs: [hidden]), fake: fake)

        let result = await HideInputTool.run(context: ctx, arguments: .init(deviceUID: "i2"))
        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/hidden-inputs/i2")
    }

    @Test func hideInputRejectsUnknownUID() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(inputDevices: [Self.device(uid: "i1", name: "Mic")]), fake: fake)

        let result = await HideInputTool.run(context: ctx, arguments: .init(deviceUID: "nope"))
        #expect(result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(text.contains("list_input_devices"))
        #expect(fake.calls.isEmpty)
    }

    // MARK: - show_input

    @Test func showInputDeletesFromHiddenInputsPath() async {
        let fake = FakePut()
        let hidden = API.HiddenDevice(deviceUID: "i1", deviceName: "USB Mic", isConnected: true)
        let ctx = Self.context(state: Self.state(hiddenInputs: [hidden]), fake: fake)

        let result = await ShowInputTool.run(context: ctx, arguments: .init(deviceUID: "i1"))

        #expect(!result.isError)
        #expect(fake.deletes == [.init(path: "/v1/hidden-inputs/i1")])
        let text = text(of: result.content[0])
        #expect(text.contains("Showed input USB Mic"))
    }

    @Test func showInputRejectsUIDThatIsNotHidden() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(inputDevices: [Self.device(uid: "i1", name: "Mic")]), fake: fake)

        let result = await ShowInputTool.run(context: ctx, arguments: .init(deviceUID: "i1"))
        #expect(result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(fake.deletes.isEmpty)
    }

    // MARK: - rename_device

    @Test func renameDevicePutsNameForOutput() async throws {
        let fake = FakePut()
        let output = Self.device(uid: "u1", name: "Desk Speakers")
        fake.responseBody = try JSONEncoder().encode(output)
        let ctx = Self.context(state: Self.state(devices: [output]), fake: fake)

        let result = await RenameDeviceTool.run(context: ctx, arguments: .init(deviceUID: "u1", name: "Desk Speakers"))

        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/devices/u1/name")
        let bodyJSON = try JSONDecoder().decode(API.PutDeviceName.self, from: fake.calls[0].body)
        #expect(bodyJSON.name == "Desk Speakers")
        #expect(text(of: result.content[0]).contains("Renamed device to Desk Speakers"))
    }

    @Test func renameDevicePutsNameForInputSide() async throws {
        let fake = FakePut()
        let input = Self.device(uid: "i1", name: "Studio Mic")
        fake.responseBody = try JSONEncoder().encode(input)
        let ctx = Self.context(state: Self.state(inputDevices: [input]), fake: fake)

        let result = await RenameDeviceTool.run(context: ctx, arguments: .init(deviceUID: "i1", name: "Studio Mic"))

        #expect(!result.isError)
        #expect(fake.calls[0].path == "/v1/devices/i1/name")
        #expect(text(of: result.content[0]).contains("Renamed input to Studio Mic"))
    }

    @Test func renameDeviceDeletesWhenNameIsNil() async {
        let fake = FakePut()
        let output = API.Device(uid: "u1", name: "User Name", systemName: "MacBook Speakers",
                                transport: "built-in", isDefault: true, volume: 0.5, muted: false, isHidden: false)
        let ctx = Self.context(state: Self.state(devices: [output]), fake: fake)

        let result = await RenameDeviceTool.run(context: ctx, arguments: .init(deviceUID: "u1", name: nil))

        #expect(!result.isError)
        #expect(fake.deletes == [.init(path: "/v1/devices/u1/name")])
        #expect(fake.calls.isEmpty)
        #expect(text(of: result.content[0]).contains("Reset device"))
        #expect(text(of: result.content[0]).contains("MacBook Speakers"))
    }

    @Test func renameDeviceRejectsUnknownUID() async {
        let fake = FakePut()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await RenameDeviceTool.run(context: ctx, arguments: .init(deviceUID: "nope", name: "X"))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(fake.calls.isEmpty)
        #expect(fake.deletes.isEmpty)
    }
}
