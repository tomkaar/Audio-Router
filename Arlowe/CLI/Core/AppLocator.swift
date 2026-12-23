import Foundation

/// Finds the Arlowe Audio Router app this tool belongs to, so the tool starts *that* copy (decision Q13): the
/// installed tool starts the installed app, a Debug build's tool the Debug app. `open -b` instead would pick any
/// copy with the bundle ID (Xcode leaves several around).
enum AppLocator {
    static let bundleID = "com.tommyk.Arlowe"

    /// The app that holds the running binary, or nil when it isn't inside one (run straight from Xcode's
    /// Products folder). Symlinks are resolved first: `/usr/local/bin/arlowe` points into the app.
    static func enclosingApp() -> URL? {
        guard let executable = Bundle.main.executableURL else { return nil }
        return enclosingApp(ofExecutable: executable.resolvingSymlinksInPath())
    }

    /// `…/Arlowe.app/Contents/Helpers/arlowe-cli` → `…/Arlowe.app`. Paths only, no file system: the shape is
    /// enough, since the build puts the tool exactly there.
    static func enclosingApp(ofExecutable executable: URL) -> URL? {
        let helpers = executable.deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
              app.pathExtension == "app" else { return nil }
        return app
    }

    /// Arguments for `/usr/bin/open`: the enclosing app if there is one, else whichever copy LaunchServices knows.
    /// `-g`: don't bring it to the front (it's a menu bar app; the terminal keeps the focus).
    static func openArguments(app: URL?) -> [String] {
        if let app { ["-g", app.path] } else { ["-g", "-b", bundleID] }
    }
}
