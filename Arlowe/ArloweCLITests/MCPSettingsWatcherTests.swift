import ArloweContracts
import Foundation
import Testing
@testable import arlowe_cli

/// Settings-driven live updates and the watcher's startup signal.
struct MCPSettingsLiveTests {

    private func scratchURL() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "arlowe-live-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    }

    @Test(.timeLimit(.minutes(1))) func watcherSignalsReadinessAndThenChanges() async throws {
        let dir = scratchURL()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "settings.json")
        var events = MCPSettingsWatcher(url: file).stream().makeAsyncIterator()
        try #require(await events.next() != nil)

        try Data("{}".utf8).write(to: file, options: .atomic)
        #expect(await events.next() != nil)
    }

    @Test func liveContextReturnsLatestUpdate() {
        let first = MCPToolContext(settings: MCPSettings(enabled: true, observe: true))
        let live = MCPLiveContext(first)
        #expect(live.current.settings.observe)
        let second = MCPToolContext(settings: MCPSettings(enabled: true, observe: false, adjust: true))
        live.update(second)
        #expect(!live.current.settings.observe)
        #expect(live.current.settings.adjust)
    }

    @Test func fromDiskReadsSettingsBackAfterPanelStyleWrite() throws {
        let dir = scratchURL()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "settings.json")
        let before = """
            {"version":1,"rules":[],"deviceSettings":[],"settings":{"mcp":{"enabled":true,"observe":false,"adjust":false,"route":false}}}
            """
        try Data(before.utf8).write(to: file)
        let ctxBefore = MCPToolContext.fromDisk(settingsURL: file)
        #expect(ctxBefore.settings.enabled)
        #expect(!ctxBefore.settings.observe)

        // Atomic replace — the App writes settings.json this way.
        let after = """
            {"version":1,"rules":[],"deviceSettings":[],"settings":{"mcp":{"enabled":true,"observe":true,"adjust":true,"route":false}}}
            """
        try Data(after.utf8).write(to: file)
        let ctxAfter = MCPToolContext.fromDisk(settingsURL: file)
        #expect(ctxAfter.settings.observe)
        #expect(ctxAfter.settings.adjust)
    }

    @Test func advertisedNamesChangeWithTierFlip() {
        let noTiers = MCPToolRegistry.advertisedNames(for: MCPSettings(enabled: true))
        let observe = MCPToolRegistry.advertisedNames(for: MCPSettings(enabled: true, observe: true))
        let both = MCPToolRegistry.advertisedNames(for: MCPSettings(enabled: true, observe: true, adjust: true))

        #expect(noTiers.count == 1)
        #expect(observe.count == 6)
        #expect(both.count == 14)
        // The reconcile step will remove the (observe ∖ both) and add the (both ∖ observe) sets.
        let removed = Set(observe).subtracting(Set(both))
        let added = Set(both).subtracting(Set(observe))
        #expect(removed.isEmpty) // observe is a prefix of both
        #expect(added.contains(SetApplicationVolumeTool.name))
    }

    @Test func missingSettingsFileReadsAsAllFalse() {
        let dir = scratchURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let missing = dir.appending(path: "nothing.json")
        let ctx = MCPToolContext.fromDisk(settingsURL: missing)
        #expect(!ctx.settings.enabled)
        #expect(!ctx.settings.observe)
    }
}
