import Foundation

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
}
