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

    @Test func observeTierAddsTheFourObserveTools() {
        let observe = MCPSettings(enabled: true, observe: true)
        let names = MCPToolRegistry.advertisedNames(for: observe)
        #expect(names == [
            GetPermissionsTool.name,
            GetAudioStateTool.name,
            ListApplicationsTool.name,
            ListAudioDevicesTool.name,
            GetApplicationTool.name,
        ])
    }

    @Test func adjustTierAddsTheFourAdjustTools() {
        let adjust = MCPSettings(enabled: true, adjust: true)
        #expect(MCPToolRegistry.advertisedNames(for: adjust) == [
            GetPermissionsTool.name,
            SetApplicationVolumeTool.name,
            SetApplicationMuteTool.name,
            SetSystemVolumeTool.name,
            SetDeviceVolumeTool.name,
        ])
    }

    @Test func routeTierAddsTheThreeRouteTools() {
        let route = MCPSettings(enabled: true, route: true)
        #expect(MCPToolRegistry.advertisedNames(for: route) == [
            GetPermissionsTool.name,
            SetApplicationOutputTool.name,
            ClearApplicationOutputTool.name,
            SetDefaultOutputTool.name,
        ])
    }

    @Test func allTiersOnAdvertisesEveryTool() {
        let all = MCPSettings(enabled: true, observe: true, adjust: true, route: true)
        #expect(MCPToolRegistry.advertisedNames(for: all).count == 12)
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
}
