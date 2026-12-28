import AppKit
import Foundation
import Synchronization

/// The browser extension's native messaging host: what this binary runs when Chrome starts it (see Main.swift).
///
/// Chrome starts one host process per `chrome.runtime.connectNative(…)` call and keeps it for as long as the
/// extension holds that port open. Messages come in on stdin and go out on stdout, framed (`NativeMessaging`).
/// When the extension disconnects, or Chrome quits, stdin ends and the host exits; its connection to Arlowe Audio Router
/// closes with it, so Arlowe Audio Router drops the browser's tabs.
///
/// Messages from the extension:
///   {"type":"hello"}                     → {"type":"hello","app","version","browser":{bundleID?,name?}}
///   {"type":"sessions","sessions":[…]}   → passed to Arlowe Audio Router (`HostBridge`), no answer
///   {"type":"artwork","requestId","data"} → passed to the app as bounded image data
/// Messages to the extension, unasked:
///   {"type":"status","connected":true}   whether Arlowe Audio Router is reachable (sent when it changes)
///   {"type":"command","tabId","command","position"?}   from Arlowe Audio Router, for one tab
///
/// **stdout is only for messages.** Anything else written there (a `print`, a library's warning) would corrupt the
/// framing and Chrome would drop the connection. Logging goes to the unified log (`Log.browser`).
enum NativeHost {
    /// The browser that started this host, from the parent process (Chrome starts hosts itself). Unknown when it's
    /// not an app, e.g. when the host is started from a terminal to test it.
    struct Browser: Encodable, Equatable, Sendable {
        var bundleID: String?
        var name: String?

        static func parent() -> Browser {
            let app = NSRunningApplication(processIdentifier: getppid())
            return Browser(bundleID: app?.bundleIdentifier, name: app?.localizedName)
        }
    }

    /// Whether these are a browser's arguments for its native messaging host: the calling extension's origin first.
    static func isBrowserLaunch(arguments: [String]) -> Bool {
        arguments.dropFirst().first?.hasPrefix("chrome-extension://") ?? false
    }

    /// Serves the browser until it closes the connection, then exits the process.
    @MainActor
    static func run() -> Never {
        // A write to a pipe or socket whose other end has gone then fails with an error, instead of killing us.
        signal(SIGPIPE, SIG_IGN)

        let origin = CommandLine.arguments.dropFirst().first ?? "?"
        let browser = Browser.parent()
        let version = ArloweApp.version
        Log.browser.info("Native host \(version, privacy: .public) started by \(browser.name ?? "?", privacy: .public) (\(browser.bundleID ?? "?", privacy: .public)) for \(origin, privacy: .public)")

        let output = Output()
        let bridge = HostBridge(.init(socketPath: SocketServer.defaultSocketURL.path, browser: browser)) { message in
            output.write(message)
        }
        bridge.start()

        var reader = NativeMessaging.Reader()
        while true {
            // Blocks until the browser sends something. Empty: stdin ended (the port was closed, or Chrome quit).
            let chunk = FileHandle.standardInput.availableData
            if chunk.isEmpty {
                Log.browser.info("Native host: the browser closed the connection")
                exit(0)
            }
            let result = reader.append(chunk)
            for length in result.skippedOversized {
                // One tab publishing a huge MediaSession field, or a browser-side bug. Drop the frame but
                // keep the connection so other tabs keep working.
                Log.browser.error("Native host: dropped oversized frame (\(length, privacy: .public) bytes)")
            }
            for data in result.messages {
                switch parse(data) {
                case .hello:
                    output.write(hello(version: version, browser: browser))
                case .sessions(let body):
                    bridge.submit(sessionsBody: body)
                case .artwork(let body):
                    bridge.submit(artworkBody: body)
                case .unreadable(let reason):
                    // The extension is ours, so this is a bug: log it, don't answer.
                    Log.browser.error("Native host: \(reason, privacy: .public)")
                }
            }
        }
    }

    // MARK: - Messages (pure)

    enum Incoming: Equatable {
        case hello
        /// The PUT body for Arlowe Audio Router with unsupported playback timings omitted.
        case sessions(Data)
        case artwork(Data)
        case unreadable(String)
    }

    /// What one message from the extension is.
    static func parse(_ message: Data) -> Incoming {
        guard let object = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any],
              let type = object["type"] as? String
        else { return .unreadable("unreadable message (\(message.count) bytes)") }
        switch type {
        case "hello":
            return .hello
        case "sessions":
            guard let sessions = object["sessions"] as? [Any] else {
                return .unreadable("sessions message without a sessions list")
            }
            let sanitized = sessions.map(withoutInvalidTiming)
            guard let body = try? JSONSerialization.data(withJSONObject: ["sessions": sanitized], options: [.sortedKeys])
            else { return .unreadable("could not encode the sessions list") }
            return .sessions(body)
        case "artwork":
            guard message.count <= BrowserArtwork.maxArtworkMessageBytes else {
                return .unreadable("artwork reply exceeds the native host's artwork limit")
            }
            return .artwork(message)
        default:
            return .unreadable("unknown message type \(type)")
        }
    }

    /// Older extensions can still send unsupported timings. Omit those fields before forwarding the batch.
    private static func withoutInvalidTiming(_ value: Any) -> Any {
        guard var session = value as? [String: Any] else { return value }
        for key in ["position", "duration"] {
            if let seconds = (session[key] as? NSNumber)?.doubleValue,
               !seconds.isFinite || seconds < 0 || seconds > AppModel.maxBrowserSeconds {
                session.removeValue(forKey: key)
            }
        }
        return session
    }

    struct Hello: Encodable, Equatable {
        var type = "hello"
        var app = "Arlowe"
        let version: String
        let browser: Browser
    }

    static func hello(version: String, browser: Browser) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings only: this can't fail.
        return try! encoder.encode(Hello(version: version, browser: browser))
    }

    // MARK: - Output

    /// stdout, one whole framed message at a time: the stdin loop (hello) and the bridge's thread (commands, status)
    /// both write, and two frames must never interleave.
    final class Output: Sendable {
        private let lock = Mutex(())

        func write(_ json: Data) {
            lock.withLock { _ in
                do {
                    try FileHandle.standardOutput.write(contentsOf: NativeMessaging.frame(json))
                } catch {
                    // The browser is gone (its end of the pipe closed): nothing left to serve.
                    Log.browser.info("Native host: can't write to the browser (\(String(describing: error), privacy: .public)), exiting")
                    exit(0)
                }
            }
        }
    }
}
