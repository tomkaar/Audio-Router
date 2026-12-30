import Foundation

enum AppEnvironment {
    /// True when the app was launched as the host of the unit-test bundle (`xcodebuild test` / ⌘U).
    /// XCTest sets this variable in the host process, and Swift Testing runs under the same host.
    /// Startup side effects like permission prompts (and later the socket server) are skipped in that case.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Marketing version from the bundle (MARKETING_VERSION build setting).
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
}
