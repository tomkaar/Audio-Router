import os

/// Unified logging, one category per area. Watch live with:
///
///     log stream --level info --predicate 'subsystem == "com.tommyk.Arlowe"'
///
/// Narrow it down with `AND category == "routing"`, or filter Console.app on the subsystem. Past logs:
/// `log show --last 1h --info --predicate '…'`. Everything logs at `info` (state changes) or `error`; nothing per
/// audio buffer (the IOProc never logs, see AudioCopy.swift).
///
/// Values are marked `privacy: .public` where useful: bundle IDs, device UIDs and paths aren't secret here, and
/// without it the unified log shows `<private>` instead.
enum Log {
    static let subsystem = "com.tommyk.Arlowe"

    /// Startup, shutdown, Launch at Login.
    static let app = Logger(subsystem: subsystem, category: "app")
    /// Socket server and every request: `PUT /v1/rules/… → 200 (2ms)`.
    static let api = Logger(subsystem: subsystem, category: "api")
    /// System Audio Recording status changes and prompts.
    static let permission = Logger(subsystem: subsystem, category: "permission")
    /// Output and input devices connected/disconnected, default output and input changes.
    static let devices = Logger(subsystem: subsystem, category: "devices")
    /// Apps starting/stopping playback.
    static let processes = Logger(subsystem: subsystem, category: "processes")
    /// settings.json loaded, rules saved/removed.
    static let rules = Logger(subsystem: subsystem, category: "rules")
    /// Routes started/stopped, learned helpers, tap errors, orphan cleanup.
    static let routing = Logger(subsystem: subsystem, category: "routing")
    /// Volume keys: Accessibility, the event tap starting/stopping, each key press taken (at debug level).
    static let keys = Logger(subsystem: subsystem, category: "keys")
    /// Currently Playing: Spotify and Music scripts that fail, artwork that can't be loaded, the MediaRemote bridge
    /// (SystemPlayers) stopping or giving up.
    static let media = Logger(subsystem: subsystem, category: "media")
    /// The browser extension: the native messaging host (a separate process Chrome starts) and its host manifest.
    static let browser = Logger(subsystem: subsystem, category: "browser")
}
