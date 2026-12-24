import Foundation

/// stderr logger for `arlowe mcp serve` (Phase 16.5).
///
/// In MCP mode stdout *is* the protocol — JSON-RPC frames the MCP client reads line by line — so anything we might
/// otherwise log goes to stderr. MCP clients (Claude Desktop, Cursor, …) capture their servers' stderr to their own
/// log files, which is where users already look. There's no separate `~/Library/Logs/Arlowe/mcp.log` and no `os_log`
/// in parallel — keep one place, keep it simple.
///
/// Format: `YYYY-MM-DDThh:mm:ss.ffffffZ pid=NNNN LEVEL message`. ISO-8601 with microseconds, plus the pid so that a
/// user reading a combined log from multiple MCP clients (each of which spawns its own `arlowe mcp serve`) can tell
/// lines apart.
enum MCPLog {
    enum Level: String {
        case debug = "DEBUG"
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"
    }

    /// Chosen by `arlowe mcp serve` from its `--verbose` / `--quiet` flags. Set once at startup.
    static let verbosity = Mutex(Level.info)

    static func debug(_ message: @autoclosure () -> String) { emit(.debug, message()) }
    static func info(_ message: @autoclosure () -> String) { emit(.info, message()) }
    static func warn(_ message: @autoclosure () -> String) { emit(.warn, message()) }
    static func error(_ message: @autoclosure () -> String) { emit(.error, message()) }

    static func setVerbosity(_ level: Level) {
        verbosity.withLock { $0 = level }
    }

    private static func emit(_ level: Level, _ message: String) {
        let min = verbosity.withLock { $0 }
        guard level.rank >= min.rank else { return }
        let line = "\(timestamp()) pid=\(ProcessInfo.processInfo.processIdentifier) \(level.rawValue) \(message)\n"
        if let data = line.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }

    private static func timestamp() -> String {
        var tv = timeval()
        gettimeofday(&tv, nil)
        var t = tv.tv_sec
        var parts = tm()
        gmtime_r(&t, &parts)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%06dZ",
                      parts.tm_year + 1900, parts.tm_mon + 1, parts.tm_mday,
                      parts.tm_hour, parts.tm_min, parts.tm_sec,
                      Int(tv.tv_usec))
    }
}

private extension MCPLog.Level {
    /// Numeric ordering so the `verbosity` floor can compare: debug < info < warn < error.
    var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warn: 2
        case .error: 3
        }
    }
}

/// Tiny Sendable mutex over a value. `OSAllocatedUnfairLock` would do the same with one more import; kept here so
/// `MCPLog` has no AppKit/Foundation-platform dependencies.
final class Mutex<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}
