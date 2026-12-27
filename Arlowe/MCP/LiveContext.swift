import Foundation
import MCP

/// A thread-safe holder for the current `MCPToolContext` (Phase 16.10). The server reads this on every tool call
/// and the file-watcher writes to it when settings.json changes. Reference semantics so the one context survives
/// across `tools/list_changed` reconciliations — closures captured by the MCP SDK hold on to this instance and
/// always see the latest settings.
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

    /// A per-call tier check (CWE-367 defence). Returns a `.notAllowed` tool result if `name`'s required
    /// tier (or the MCP master switch) is currently off, else nil. Tool handlers consult this before doing
    /// any work so a tier revoked between `tools/list` and the actual call cannot slip through — even if the
    /// reconciler hasn't yet removed the registration.
    func tierGuard(for name: String) -> CallTool.Result? {
        let settings = current.settings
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
        default: true
        }
        guard !allowed else { return nil }
        return MCPToolResult.failure(
            .notAllowed,
            summary: "Tool \(name) requires the \(tier) tier, which is currently off.",
            hint: "Ask the user to enable settings.mcp.\(tier)."
        )
    }
}
