import Testing
@testable import arlowe_cli

/// CLI helper commands (Phase 16.11) — plan-level tests mirror the SettingsPlan style so we exercise the same
/// plumbing without a real socket.
struct MCPSettingsPlanTests {

    private func settings(enabled: Bool = false, observe: Bool = false, adjust: Bool = false, route: Bool = false) -> MCPSettings {
        MCPSettings(enabled: enabled, observe: observe, adjust: adjust, route: route)
    }

    // MARK: - enable / disable

    @Test func enableWhenOffSendsPutWithEnabledTrue() {
        let plan = MCPSettingsPlan.enable(true, current: settings(enabled: false))
        #expect(plan.requests.count == 1)
        #expect(plan.requests[0].action == .putSettings(API.PutSettings(mcp: API.PutMCPSettings(enabled: true))))
        #expect(plan.message.contains("enabled"))
    }

    @Test func enableWhenAlreadyOnSendsNothing() {
        let plan = MCPSettingsPlan.enable(true, current: settings(enabled: true))
        #expect(plan.requests.isEmpty)
        #expect(plan.message.contains("already"))
    }

    @Test func disableWhenOnSendsPutWithEnabledFalse() {
        let plan = MCPSettingsPlan.enable(false, current: settings(enabled: true))
        #expect(plan.requests.count == 1)
        #expect(plan.requests[0].action == .putSettings(API.PutSettings(mcp: API.PutMCPSettings(enabled: false))))
    }

    @Test func disableWhenAlreadyOffSendsNothing() {
        let plan = MCPSettingsPlan.enable(false, current: settings(enabled: false))
        #expect(plan.requests.isEmpty)
    }

    // MARK: - allow / deny

    @Test func allowObserveWhenOffSendsPutWithObserveTrue() {
        let plan = MCPSettingsPlan.allow(.observe, true, current: settings(enabled: true))
        #expect(plan.requests.count == 1)
        #expect(plan.requests[0].action == .putSettings(API.PutSettings(mcp: API.PutMCPSettings(observe: true))))
        #expect(plan.message.contains("'observe' allowed"))
        #expect(!plan.message.contains("master is off"))
    }

    @Test func allowAdjustWhenMasterOffFlagsTheMasterState() {
        let plan = MCPSettingsPlan.allow(.adjust, true, current: settings(enabled: false))
        #expect(plan.requests.count == 1)
        #expect(plan.requests[0].action == .putSettings(API.PutSettings(mcp: API.PutMCPSettings(adjust: true))))
        #expect(plan.message.contains("master is off"))
    }

    @Test func denyRouteWhenOnSendsPutWithRouteFalse() {
        let plan = MCPSettingsPlan.allow(.route, false, current: settings(enabled: true, route: true))
        #expect(plan.requests.count == 1)
        #expect(plan.requests[0].action == .putSettings(API.PutSettings(mcp: API.PutMCPSettings(route: false))))
        #expect(plan.message.contains("denied"))
    }

    @Test func allowWhenAlreadyInDesiredStateSendsNothing() {
        let plan = MCPSettingsPlan.allow(.observe, true, current: settings(enabled: true, observe: true))
        #expect(plan.requests.isEmpty)
        #expect(plan.message.contains("already"))
    }

    // MARK: - Command parsing

    @Test func allowAcceptsThreeTiers() throws {
        let observe = try #require(try ArloweCommand.parseAsRoot(["mcp", "allow", "observe"]) as? MCP.Allow)
        #expect(observe.tier.value == .observe)
        let adjust = try #require(try ArloweCommand.parseAsRoot(["mcp", "allow", "adjust"]) as? MCP.Allow)
        #expect(adjust.tier.value == .adjust)
        let route = try #require(try ArloweCommand.parseAsRoot(["mcp", "allow", "route"]) as? MCP.Allow)
        #expect(route.tier.value == .route)
    }

    @Test func allowRejectsUnknownTier() {
        #expect(throws: (any Error).self) {
            _ = try ArloweCommand.parseAsRoot(["mcp", "allow", "nonsense"])
        }
    }

    @Test func statusAndToolsTakeJsonFlag() throws {
        let status = try #require(try ArloweCommand.parseAsRoot(["mcp", "status", "--json"]) as? MCP.Status)
        #expect(status.output.json)
        let tools = try #require(try ArloweCommand.parseAsRoot(["mcp", "tools", "--json"]) as? MCP.Tools)
        #expect(tools.output.json)
    }
}
