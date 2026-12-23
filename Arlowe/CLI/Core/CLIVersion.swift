import Foundation

/// The tool's own version, for `arlowe --version`. Never asks the app: that's `arlowe status`'s job.
enum CLIVersion {
    /// MARKETING_VERSION, read from the Info.plist that Xcode writes into the binary itself
    /// (CREATE_INFOPLIST_SECTION_IN_BINARY: a command line tool has no bundle to keep an Info.plist in). Release
    /// builds set MARKETING_VERSION from the tag for every target, so the tool and the app always match.
    static var current: String { version(in: Bundle.main.infoDictionary) }

    static func version(in info: [String: Any]?) -> String {
        guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty else { return "unknown" }
        return version
    }
}
