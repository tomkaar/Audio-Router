import ArloweContracts
import Foundation
import Testing
@testable import arlowe_cli

/// Tier-gated tool advertising (Phase 16.6). Each tier combination has an advertised set.
struct MCPToolRegistryTests {
    @Test func getPermissionsIsAlwaysAdvertised() {
        let empty = MCPSettings(enabled: true)
        #expect(MCPToolRegistry.advertisedNames(for: empty).contains(GetPermissionsTool.name))

        let allOff = MCPSettings(enabled: false)
        #expect(MCPToolRegistry.advertisedNames(for: allOff).contains(GetPermissionsTool.name))

        let allOn = MCPSettings(enabled: true, observe: true, adjust: true, route: true)
        #expect(MCPToolRegistry.advertisedNames(for: allOn).contains(GetPermissionsTool.name))
    }

    @Test func observeTierAddsTheFiveObserveTools() {
        let observe = MCPSettings(enabled: true, observe: true)
        let names = MCPToolRegistry.advertisedNames(for: observe)
        #expect(names == [
            GetPermissionsTool.name,
            GetAudioStateTool.name,
            ListApplicationsTool.name,
            ListAudioDevicesTool.name,
            ListInputDevicesTool.name,
            GetApplicationTool.name,
        ])
    }

    @Test func adjustTierAddsTheEightAdjustTools() {
        let adjust = MCPSettings(enabled: true, adjust: true)
        #expect(MCPToolRegistry.advertisedNames(for: adjust) == [
            GetPermissionsTool.name,
            SetApplicationVolumeTool.name,
            SetApplicationMuteTool.name,
            SetSystemVolumeTool.name,
            SetDeviceVolumeTool.name,
            SetInputVolumeTool.name,
            HideInputTool.name,
            ShowInputTool.name,
            RenameDeviceTool.name,
        ])
    }

    @Test func routeTierAddsTheFourRouteTools() {
        let route = MCPSettings(enabled: true, route: true)
        #expect(MCPToolRegistry.advertisedNames(for: route) == [
            GetPermissionsTool.name,
            SetApplicationOutputTool.name,
            ClearApplicationOutputTool.name,
            SetDefaultOutputTool.name,
            SetDefaultInputTool.name,
        ])
    }

    @Test func allTiersOnAdvertisesEveryTool() {
        let all = MCPSettings(enabled: true, observe: true, adjust: true, route: true)
        #expect(MCPToolRegistry.advertisedNames(for: all).count == 18)
    }

    @Test func tableSelfConsistency() {
        #expect(MCPToolRegistry.table.count == 18)
        #expect(MCPToolRegistry.table.allSatisfy { $0.tool.name == $0.name })
    }

    @Test func getPermissionsPayloadReportsCurrentTiers() {
        let settings = MCPSettings(enabled: true, observe: true, adjust: false, route: true)
        let payload = GetPermissionsTool.payload(for: settings)
        #expect(payload.enabled)
        #expect(payload.tiers.first { $0.name == "observe" }?.allowed == true)
        #expect(payload.tiers.first { $0.name == "adjust" }?.allowed == false)
        #expect(payload.tiers.first { $0.name == "route" }?.allowed == true)
        #expect(payload.availableTools.contains(GetAudioStateTool.name))
    }

    @Test func getPermissionsTiersNameTheSettingPathToTheUserSetting() {
        let payload = GetPermissionsTool.payload(for: MCPSettings(enabled: true))
        #expect(payload.tiers.map(\.settingPath) == [
            "settings.mcp.observe",
            "settings.mcp.adjust",
            "settings.mcp.route",
        ])
    }

    @Test func humanSummaryListsAllowedTiers() {
        let none = MCPSettings(enabled: true)
        #expect(GetPermissionsTool.humanSummary(for: none).contains("no tiers are allowed"))

        let some = MCPSettings(enabled: true, observe: true, route: true)
        let summary = GetPermissionsTool.humanSummary(for: some)
        #expect(summary.contains("observe"))
        #expect(summary.contains("route"))
        #expect(!summary.contains("adjust"))
    }

    @Test func tierGuardRefusesToolsWhoseTierIsOff() throws {
        try withSettings(MCPSettings(enabled: true)) { live, file in
            #expect(live.tierGuard(for: GetPermissionsTool.name) == nil)
            #expect(live.tierGuard(for: ListApplicationsTool.name) != nil)
            #expect(live.tierGuard(for: SetSystemVolumeTool.name) != nil)
            #expect(live.tierGuard(for: SetDefaultOutputTool.name) != nil)

            try write(MCPSettings(enabled: true, observe: true), to: file)
            #expect(live.tierGuard(for: ListApplicationsTool.name) == nil)
            #expect(live.tierGuard(for: SetSystemVolumeTool.name) != nil)
            #expect(live.tierGuard(for: SetDefaultOutputTool.name) != nil)
        }
    }

    @Test func tierGuardRefusesToolsWhenMasterIsOff() throws {
        try withSettings(MCPSettings(observe: true, adjust: true, route: true)) { live, _ in
            #expect(live.tierGuard(for: GetPermissionsTool.name) != nil)
            #expect(live.tierGuard(for: ListApplicationsTool.name) != nil)
            #expect(live.tierGuard(for: SetSystemVolumeTool.name) != nil)
        }
    }

    @Test func tierGuardReadsRevocationAndMissingSettingsBeforeTheWatcherUpdates() throws {
        try withSettings(MCPSettings(enabled: true, adjust: true)) { live, file in
            #expect(live.tierGuard(for: SetSystemVolumeTool.name) == nil)
            try write(MCPSettings(enabled: true), to: file)
            #expect(live.current.settings.adjust)
            #expect(live.tierGuard(for: SetSystemVolumeTool.name) != nil)

            try FileManager.default.removeItem(at: file)
            #expect(!live.authorizationSettings.enabled)
            #expect(live.tierGuard(for: SetSystemVolumeTool.name) != nil)
        }
    }

    private func withSettings(_ settings: MCPSettings, _ body: (MCPLiveContext, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "settings.json")
        try write(settings, to: file)
        try body(MCPLiveContext(.fromDisk(settingsURL: file)), file)
    }

    private func write(_ settings: MCPSettings, to file: URL) throws {
        let data = try JSONEncoder().encode(["settings": ["mcp": settings]])
        try data.write(to: file, options: .atomic)
    }
}
