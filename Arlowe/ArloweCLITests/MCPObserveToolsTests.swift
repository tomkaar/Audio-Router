import ArloweContracts
import Foundation
import MCP
import Testing
@testable import arlowe_cli

/// Observe-tier MCP tools (Phase 16.7). Each tool is driven through its `run(context:)` entry with a fake
/// `MCPAppClient` so no socket or App is required.
struct MCPObserveToolsTests {

    // MARK: - Shared fixtures

    private static func device(uid: String, name: String, isDefault: Bool = false, isHidden: Bool = false, volume: Double? = 0.5, transport: String = "built-in") -> API.Device {
        API.Device(uid: uid, name: name, systemName: name, transport: transport, isDefault: isDefault, volume: volume, muted: false, isHidden: isHidden)
    }

    private static func app(bundleId: String, name: String, isPlaying: Bool = false) -> API.App {
        API.App(bundleId: bundleId, name: name, isPlaying: isPlaying)
    }

    private static func rule(bundleId: String, deviceName: String?, status: String = "active") -> API.Rule {
        API.Rule(
            bundleId: bundleId, appName: nil, deviceUID: "uid-\(bundleId)",
            followsSystemDefault: false, deviceName: deviceName,
            volume: 1.0, muted: false, status: status, error: nil,
            destinations: []
        )
    }

    private static func sampleState(
        apps: [API.App] = [],
        rules: [API.Rule] = [],
        devices: [API.Device] = [],
        inputDevices: [API.Device] = []
    ) -> API.State {
        API.State(
            version: "0.1.0",
            permission: "granted",
            devices: devices,
            apps: apps,
            rules: rules,
            systemVolume: devices.first { $0.isDefault }.map {
                API.SystemVolume(deviceUID: $0.uid, deviceName: $0.name, volume: 0.6, muted: false)
            },
            activeAudioDevice: nil,
            hiddenDevices: [],
            settings: API.Settings(showVolumeHUD: false, volumeHUDPosition: .topRight, mcp: MCPSettings(enabled: true, observe: true)),
            inputDevices: inputDevices,
            hiddenInputs: []
        )
    }

    private static func context(state: API.State) -> MCPToolContext {
        MCPToolContext(
            settings: state.settings.mcp,
            appClient: MCPAppClient(fetchState: { state })
        )
    }

    private static func notRunningContext() -> MCPToolContext {
        MCPToolContext(
            settings: MCPSettings(enabled: true, observe: true),
            appClient: MCPAppClient(fetchState: { throw MCPAppClient.NotRunning() })
        )
    }

    // MARK: - get_audio_state

    @Test func getAudioStateReportsDefaultAndPlayingApps() async throws {
        let state = Self.sampleState(
            apps: [Self.app(bundleId: "a", name: "A", isPlaying: true), Self.app(bundleId: "b", name: "B", isPlaying: false)],
            rules: [Self.rule(bundleId: "a", deviceName: "Headphones")],
            devices: [Self.device(uid: "u1", name: "MacBook Speakers", isDefault: true)]
        )
        let result = await GetAudioStateTool.run(context: Self.context(state: state))
        #expect(!result.isError)
        try #require(result.content.count == 1)
        let text = text(of: result.content[0])
        #expect(text.contains("MacBook Speakers"))
        #expect(text.contains("1 app playing"))
        #expect(text.contains("\"bundleId\":\"a\""))
    }

    @Test func getAudioStateReturnsNotRunningWhenSocketDown() async {
        let result = await GetAudioStateTool.run(context: Self.notRunningContext())
        #expect(result.isError)
        #expect(text(of: result.content[0]).contains("isn't running"))
        #expect(text(of: result.content[0]).contains(MCPToolResult.ErrorCode.arloweNotRunning.rawValue))
    }

    // MARK: - list_applications

    @Test func listApplicationsIncludesRuleMetadata() async throws {
        let state = Self.sampleState(
            apps: [Self.app(bundleId: "a", name: "A", isPlaying: true), Self.app(bundleId: "b", name: "B")],
            rules: [Self.rule(bundleId: "a", deviceName: "AirPods", status: "waiting-for-app")]
        )
        let result = await ListApplicationsTool.run(context: Self.context(state: state))
        #expect(!result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains("2 apps"))
        #expect(text.contains("AirPods"))
        #expect(text.contains("waiting-for-app"))
    }

    @Test func listApplicationsReturnsNotRunning() async {
        let result = await ListApplicationsTool.run(context: Self.notRunningContext())
        #expect(result.isError)
    }

    // MARK: - list_audio_devices

    @Test func listAudioDevicesFlagsDefaultAndHidden() async throws {
        let state = Self.sampleState(devices: [
            Self.device(uid: "u1", name: "Speakers", isDefault: true),
            Self.device(uid: "u2", name: "Hidden HDMI", isHidden: true, volume: nil, transport: "hdmi"),
        ])
        let result = await ListAudioDevicesTool.run(context: Self.context(state: state))
        #expect(!result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains("default: Speakers"))
        #expect(text.contains("2 output devices"))
        #expect(text.contains("\"isHidden\":true"))
        #expect(text.contains("\"transport\":\"hdmi\""))
    }

    @Test func listAudioDevicesReturnsNotRunning() async {
        let result = await ListAudioDevicesTool.run(context: Self.notRunningContext())
        #expect(result.isError)
    }

    // MARK: - list_input_devices

    @Test func listInputDevicesFlagsDefaultAndHidden() async throws {
        let state = Self.sampleState(inputDevices: [
            Self.device(uid: "i1", name: "MacBook Microphone", isDefault: true),
            Self.device(uid: "i2", name: "Hidden USB Mic", isHidden: true, volume: nil, transport: "usb"),
        ])
        let result = await ListInputDevicesTool.run(context: Self.context(state: state))
        #expect(!result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains("2 input devices"))
        #expect(text.contains("default: MacBook Microphone"))
        #expect(text.contains("\"isHidden\":true"))
        #expect(text.contains("\"transport\":\"usb\""))
    }

    @Test func listInputDevicesReportsNoDefaultWhenMissing() async throws {
        let state = Self.sampleState(inputDevices: [Self.device(uid: "i1", name: "Mic")])
        let result = await ListInputDevicesTool.run(context: Self.context(state: state))
        #expect(!result.isError)
        #expect(text(of: result.content[0]).contains("default: none"))
    }

    @Test func listInputDevicesReturnsNotRunning() async {
        let result = await ListInputDevicesTool.run(context: Self.notRunningContext())
        #expect(result.isError)
    }

    // MARK: - get_application

    @Test func getApplicationReturnsAppWithItsRule() async {
        let state = Self.sampleState(
            apps: [Self.app(bundleId: "com.spotify.client", name: "Spotify", isPlaying: true)],
            rules: [Self.rule(bundleId: "com.spotify.client", deviceName: "AirPods")]
        )
        let result = await GetApplicationTool.run(
            context: Self.context(state: state),
            arguments: .init(bundleId: "com.spotify.client")
        )
        #expect(!result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains("Spotify — playing; routed to AirPods"))
    }

    @Test func getApplicationFindsRuleEvenWithoutRunningProcess() async {
        let state = Self.sampleState(
            apps: [],
            rules: [Self.rule(bundleId: "com.vlc", deviceName: "Speakers")]
        )
        let result = await GetApplicationTool.run(
            context: Self.context(state: state),
            arguments: .init(bundleId: "com.vlc")
        )
        #expect(!result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains("not playing"))
        #expect(text.contains("routed to Speakers"))
    }

    @Test func getApplicationFailsWithUnknownAppCode() async {
        let state = Self.sampleState(apps: [Self.app(bundleId: "a", name: "A")])
        let result = await GetApplicationTool.run(
            context: Self.context(state: state),
            arguments: .init(bundleId: "com.nope")
        )
        #expect(result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains(MCPToolResult.ErrorCode.unknownApp.rawValue))
        #expect(text.contains("list_applications"))
    }

    @Test func getApplicationReturnsNotRunning() async {
        let result = await GetApplicationTool.run(
            context: Self.notRunningContext(),
            arguments: .init(bundleId: "a")
        )
        #expect(result.isError)
        let text = text(of: result.content[0])
        #expect(text.contains(MCPToolResult.ErrorCode.arloweNotRunning.rawValue))
    }

    // MARK: - helpers

    private func text(of content: Tool.Content) -> String {
        if case .text(let s, _, _) = content { return s }
        return ""
    }
}
