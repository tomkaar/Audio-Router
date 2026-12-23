import Foundation

/// The file that tells a Chromium browser where the extension's native messaging host is: a JSON "host manifest" named after the
/// host, in the browser's `NativeMessagingHosts` folder. Chrome reads it when the extension calls
/// `chrome.runtime.connectNative("com.tommyk.arloweaudiorouter")`, checks the extension is in `allowed_origins`, and starts
/// `path` (this app's own binary; see Main.swift).
///
/// Arlowe Audio Router writes it on every launch, so the path follows the app when it moves (an Xcode run points it at the
/// DerivedData build until the installed copy launches again). Only for browsers that are installed (their
/// support folder exists), and only when the content differs, so an unchanged file isn't touched.
///
/// Every Chromium browser reads the same file, each from its own folder (13.6), and runs the same extension (same
/// ID, from the manifest's `key`). The host names the browser from its parent process, so nothing per browser is
/// needed beyond the folder.
enum BrowserHostManifest {
    /// The host's name, as the extension passes it to `connectNative`. Chrome allows lowercase letters, digits, `_`
    /// and dots.
    static let hostName = "com.tommyk.arloweaudiorouter"
    /// The extension's ID, fixed by the public `key` in chrome-extension/public/manifest.json.
    static let chromeExtensionID = "oonpihdjfcceobdjooiehggbdkfblknl"

    struct Browser: Equatable, Sendable {
        let name: String
        /// The browser's own folder in ~/Library/Application Support. Its existence means it's installed.
        let supportFolder: URL

        var manifestURL: URL {
            supportFolder.appending(path: "NativeMessagingHosts").appending(path: "\(BrowserHostManifest.hostName).json")
        }
    }

    /// The browsers we write a manifest for, with their user data folder in ~/Library/Application Support; the
    /// manifest goes in its `NativeMessagingHosts`. Chrome's and Chromium's are in Chrome's docs, Edge's in
    /// Microsoft's; Brave's, Arc's and Vivaldi's follow their user data folders (not documented by them).
    static let knownBrowsers: [(name: String, folder: String)] = [
        ("Google Chrome", "Google/Chrome"),
        ("Google Chrome Beta", "Google/Chrome Beta"),
        ("Google Chrome Canary", "Google/Chrome Canary"),
        ("Chromium", "Chromium"),
        ("Microsoft Edge", "Microsoft Edge"),
        ("Brave Browser", "BraveSoftware/Brave-Browser"),
        ("Arc", "Arc/User Data"),
        ("Vivaldi", "Vivaldi"),
    ]

    static func browsers(home: URL) -> [Browser] {
        let support = home.appending(path: "Library/Application Support")
        return knownBrowsers.map { Browser(name: $0.name, supportFolder: support.appending(path: $0.folder)) }
    }

    /// The manifest's content: stable (sorted keys) so an unchanged one compares equal.
    static func json(executablePath: String) -> Data {
        let manifest: [String: Any] = [
            "name": hostName,
            "description": "Arlowe Audio Router: shows and controls what your browser tabs play",
            "path": executablePath,
            "type": "stdio",
            "allowed_origins": ["chrome-extension://\(chromeExtensionID)/"],
        ]
        // Only strings and an array of strings: this can't fail.
        return try! JSONSerialization.data(withJSONObject: manifest,
                                           options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    enum InstallResult: Equatable, Sendable {
        case written, unchanged, browserNotInstalled
    }

    /// Writes the manifest for `browser`, unless it isn't installed or the file already says the same.
    static func install(for browser: Browser, executablePath: String) throws -> InstallResult {
        let files = FileManager.default
        guard files.fileExists(atPath: browser.supportFolder.path) else { return .browserNotInstalled }
        let content = json(executablePath: executablePath)
        if (try? Data(contentsOf: browser.manifestURL)) == content { return .unchanged }
        try files.createDirectory(at: browser.manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: browser.manifestURL, options: .atomic)
        return .written
    }

    /// Installs for every known browser that's installed, and logs what happened. Never throws: a browser we can't
    /// write for just doesn't get a section in the panel.
    static func installAll(executablePath: String? = Bundle.main.executablePath,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard let executablePath else { return }
        for browser in browsers(home: home) {
            do {
                let result = try install(for: browser, executablePath: executablePath)
                if result == .written {
                    Log.browser.info("Host manifest for \(browser.name, privacy: .public) written: \(browser.manifestURL.path, privacy: .public) → \(executablePath, privacy: .public)")
                }
            } catch {
                Log.browser.error("Host manifest for \(browser.name, privacy: .public) not written: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
