import os

/// Unified logging. Watch live with:
///   log stream --level debug --predicate 'subsystem == "com.tommyk.AudioRouter"'
/// or filter Console.app on the subsystem. One category per area makes it easy to narrow down.
enum Log {
    static let subsystem = "com.tommyk.AudioRouter"

    static let app = Logger(subsystem: subsystem, category: "app")
    static let api = Logger(subsystem: subsystem, category: "api")
    static let permission = Logger(subsystem: subsystem, category: "permission")
    static let devices = Logger(subsystem: subsystem, category: "devices")
    static let processes = Logger(subsystem: subsystem, category: "processes")
    static let routing = Logger(subsystem: subsystem, category: "routing")
}
