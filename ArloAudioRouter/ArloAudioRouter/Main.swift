import SwiftUI

/// The process's entry point.
///
/// Normally this is Arlo Audio Router, the menu bar app. But the same binary is also the browser extension's **native
/// messaging host**: Chrome starts it with the extension's origin as the first argument (`chrome-extension://<id>/`)
/// and talks to it over stdin/stdout. Then only `NativeHost` runs: no app, no menu bar icon, no socket server, and the
/// process exits when Chrome closes the connection.
///
/// **Why the app's own binary, not a separate helper tool:** no second target to build, sign and notarize, and the
/// host can use the app's code (logging, and in 13.2.3 the socket API client). The cost: host processes are also
/// named "ArloAudioRouter" in Activity Monitor and `pgrep`, so scripts that look for the app by name must skip them
/// (scripts/install.sh does: they're the ones with a `chrome-extension://` argument).
@main
enum Main {
    @MainActor
    static func main() {
        if NativeHost.isBrowserLaunch(arguments: CommandLine.arguments) {
            NativeHost.run()
        } else {
            ArloAudioRouterApp.main()
        }
    }
}
