import ArloweContracts
import Foundation
import MCP

/// A thread-safe holder for the tool list's settings snapshot and the app client. The watcher updates the
/// snapshot to reconcile registrations. Tool authorization reads the settings file directly.
final class MCPLiveContext: @unchecked Sendable {
    private let lock = NSLock()
    private var _current: MCPToolContext

    init(_ initial: MCPToolContext) { self._current = initial }

    var current: MCPToolContext {
        lock.lock(); defer { lock.unlock() }
        return _current
    }

    /// Replaces the stored context. Returns the previous value so the caller can diff advertised tools.
    @discardableResult
    func update(_ new: MCPToolContext) -> MCPToolContext {
        lock.lock(); defer { lock.unlock() }
        let old = _current
        _current = new
        return old
    }

    /// Missing or invalid settings have all tiers and the master switch off.
    var authorizationSettings: MCPSettings { MCPSettings.read(from: current.settingsURL) }

    /// Check the current permissions before work, even while a settings update is waiting for reconciliation.
    func tierGuard(for name: String) -> CallTool.Result? {
        Self.tierGuard(for: name, settings: authorizationSettings)
    }

    static func tierGuard(for name: String, settings: MCPSettings) -> CallTool.Result? {
        if !settings.enabled {
            return MCPToolResult.failure(
                .notAllowed,
                summary: "MCP is turned off in Arlowe's panel.",
                hint: "Ask the user to enable settings.mcp.enabled."
            )
        }
        let tier = MCPToolRegistry.tier(for: name)
        let allowed: Bool = switch tier {
        case "always": true
        case "observe": settings.observe
        case "adjust": settings.adjust
        case "route": settings.route
        default: false
        }
        guard !allowed else { return nil }
        return MCPToolResult.failure(
            .notAllowed,
            summary: "Tool \(name) requires the \(tier) tier, which is currently off.",
            hint: "Ask the user to enable settings.mcp.\(tier)."
        )
    }
}
