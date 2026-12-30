import ArloweContracts
import Foundation
import MCP
import Testing
@testable import arlowe_cli

/// Route-tier MCP tools (Phase 16.9).
struct MCPRouteToolsTests {

    final class FakeCalls: @unchecked Sendable {
        struct Put: Equatable { let path: String; let body: Data }
        struct Delete: Equatable { let path: String }
        var puts: [Put] = []
        var deletes: [Delete] = []
        var putResponseBody: Data = Data("{}".utf8)
        var putError: Error?
        var deleteError: Error?
    }

    private static func device(uid: String, name: String, isDefault: Bool = false) -> API.Device {
        API.Device(uid: uid, name: name, systemName: name, transport: "built-in", isDefault: isDefault, volume: 0.5, muted: false, isHidden: false)
    }

    private static func rule(bundleId: String, deviceUID: String? = "uid-rule", deviceName: String = "Speakers", followsSystemDefault: Bool = false) -> API.Rule {
        API.Rule(
            bundleId: bundleId, appName: bundleId, deviceUID: deviceUID,
            followsSystemDefault: followsSystemDefault, deviceName: deviceName,
            volume: 1.0, muted: false, status: "active", error: nil, destinations: []
        )
    }

    private static func state(rules: [API.Rule] = [], devices: [API.Device] = [], inputDevices: [API.Device] = []) -> API.State {
        API.State(
            version: "0.1.0", permission: "granted", devices: devices, apps: [],
            rules: rules, systemVolume: nil, activeAudioDevice: nil, hiddenDevices: [],
            settings: API.Settings(showVolumeHUD: false, volumeHUDPosition: .topRight, mcp: MCPSettings(enabled: true, route: true)),
            inputDevices: inputDevices, hiddenInputs: []
        )
    }

    private static func context(state baseState: API.State, fake: FakeCalls) -> MCPToolContext {
        MCPToolContext(
            settings: baseState.settings.mcp,
            appClient: MCPAppClient(
                fetchState: { baseState },
                put: { path, body in
                    fake.puts.append(.init(path: path, body: body))
                    if let e = fake.putError { throw e }
                    return fake.putResponseBody
                },
                delete: { path in
                    fake.deletes.append(.init(path: path))
                    if let e = fake.deleteError { throw e }
                }
            )
        )
    }

    private func text(of content: Tool.Content) -> String {
        if case .text(let s, _, _) = content { return s }
        return ""
    }

    // MARK: - set_application_output

    @Test func setApplicationOutputRoutesToValidatedDeviceUID() async throws {
        let fake = FakeCalls()
        let rule = Self.rule(bundleId: "a", deviceUID: "u1", deviceName: "AirPods")
        fake.putResponseBody = try JSONEncoder().encode(rule)
        let device = Self.device(uid: "u1", name: "AirPods")
        let ctx = Self.context(state: Self.state(devices: [device]), fake: fake)

        let result = await SetApplicationOutputTool.run(
            context: ctx, arguments: .init(bundleId: "a", deviceUID: "u1"))

        #expect(!result.isError)
        #expect(fake.puts.count == 1)
        // "Only there", decided by the app: not the rule's main device with the others left playing.
        #expect(fake.puts[0].path == "/v1/rules/a/output")
        #expect(try JSONDecoder().decode(API.PutAppOutput.self, from: fake.puts[0].body) == API.PutAppOutput(device: "u1", add: nil))
        #expect(text(of: result.content[0]).contains("AirPods"))
    }

    @Test func setApplicationOutputAcceptsDefaultSentinel() async throws {
        let fake = FakeCalls()
        let rule = Self.rule(bundleId: "a", deviceUID: nil, deviceName: "Speakers", followsSystemDefault: true)
        fake.putResponseBody = try JSONEncoder().encode(rule)
        let ctx = Self.context(state: Self.state(), fake: fake)

        let result = await SetApplicationOutputTool.run(
            context: ctx, arguments: .init(bundleId: "a", deviceUID: SetApplicationOutputTool.followSystemDefaultToken))

        #expect(!result.isError)
        #expect(text(of: result.content[0]).contains("system default"))
        #expect(try JSONDecoder().decode(API.PutAppOutput.self, from: fake.puts[0].body) == API.PutAppOutput(device: "default", add: nil))
    }

    @Test func setApplicationOutputRejectsUnknownDevice() async {
        let fake = FakeCalls()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await SetApplicationOutputTool.run(
            context: ctx, arguments: .init(bundleId: "a", deviceUID: "nope"))

        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(text(of: result.content[0]).contains("or pass 'default' to follow the system default"))
        #expect(fake.puts.isEmpty)
    }

    // MARK: - clear_application_output

    @Test func clearApplicationOutputDeletesExistingRule() async {
        let fake = FakeCalls()
        let ctx = Self.context(state: Self.state(rules: [Self.rule(bundleId: "a")]), fake: fake)

        let result = await ClearApplicationOutputTool.run(context: ctx, arguments: .init(bundleId: "a"))

        #expect(!result.isError)
        #expect(fake.deletes.count == 1)
        #expect(fake.deletes[0].path == "/v1/rules/a")
        #expect(text(of: result.content[0]).contains("Rule for 'a' removed"))
        #expect(text(of: result.content[0]).contains("\"hadRule\":true"))
    }

    @Test func clearApplicationOutputStillSucceedsWithNoRule() async {
        let fake = FakeCalls()
        let ctx = Self.context(state: Self.state(rules: []), fake: fake)

        let result = await ClearApplicationOutputTool.run(context: ctx, arguments: .init(bundleId: "a"))

        #expect(!result.isError)
        #expect(fake.deletes.count == 1) // still sent, the API is idempotent
        #expect(text(of: result.content[0]).contains("nothing to remove"))
        #expect(text(of: result.content[0]).contains("\"hadRule\":false"))
    }

    @Test func clearApplicationOutputReportsNotRunning() async {
        let ctx = MCPToolContext(
            settings: MCPSettings(enabled: true, route: true),
            appClient: MCPAppClient(
                fetchState: { throw MCPAppClient.NotRunning() },
                put: { _, _ in throw MCPAppClient.NotRunning() },
                delete: { _ in throw MCPAppClient.NotRunning() }
            )
        )
        let result = await ClearApplicationOutputTool.run(context: ctx, arguments: .init(bundleId: "a"))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.arloweNotRunning.rawValue))
    }

    // MARK: - set_default_output

    @Test func setDefaultOutputValidatesUIDAndSendsPut() async throws {
        let fake = FakeCalls()
        let device = Self.device(uid: "u1", name: "Speakers", isDefault: true)
        fake.putResponseBody = try JSONEncoder().encode(device)
        let ctx = Self.context(state: Self.state(devices: [device]), fake: fake)

        let result = await SetDefaultOutputTool.run(context: ctx, arguments: .init(deviceUID: "u1"))

        #expect(!result.isError)
        #expect(fake.puts[0].path == "/v1/default-output")
        #expect(String(decoding: fake.puts[0].body, as: UTF8.self) == "{\"deviceUID\":\"u1\"}")
        #expect(text(of: result.content[0]).contains("System default output → Speakers"))
        #expect(text(of: result.content[0]).contains("Speakers"))
    }

    @Test func setDefaultOutputRejectsUnknownUID() async {
        let fake = FakeCalls()
        let ctx = Self.context(state: Self.state(devices: [Self.device(uid: "u1", name: "Speakers")]), fake: fake)

        let result = await SetDefaultOutputTool.run(context: ctx, arguments: .init(deviceUID: "nope"))
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(text(of: result.content[0]).contains("list_audio_devices"))
        #expect(fake.puts.isEmpty)
    }

    // MARK: - set_default_input

    @Test func setDefaultInputValidatesUIDAndSendsPut() async throws {
        let fake = FakeCalls()
        let input = Self.device(uid: "i1", name: "MacBook Microphone", isDefault: true)
        fake.putResponseBody = try JSONEncoder().encode(input)
        let ctx = Self.context(state: Self.state(inputDevices: [input]), fake: fake)

        let result = await SetDefaultInputTool.run(context: ctx, arguments: .init(deviceUID: "i1"))

        #expect(!result.isError)
        #expect(fake.puts[0].path == "/v1/default-input")
        #expect(String(decoding: fake.puts[0].body, as: UTF8.self) == "{\"deviceUID\":\"i1\"}")
        let text = text(of: result.content[0])
        #expect(text.contains("System default input → MacBook Microphone"))
    }

    @Test func setDefaultInputRejectsUnknownUID() async {
        let fake = FakeCalls()
        let ctx = Self.context(state: Self.state(inputDevices: [Self.device(uid: "i1", name: "Mic")]), fake: fake)

        let result = await SetDefaultInputTool.run(context: ctx, arguments: .init(deviceUID: "nope"))
        #expect(result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains(MCPToolResult.ErrorCode.unknownDevice.rawValue))
        #expect(text.contains("list_input_devices"))
        #expect(fake.puts.isEmpty)
    }
}
