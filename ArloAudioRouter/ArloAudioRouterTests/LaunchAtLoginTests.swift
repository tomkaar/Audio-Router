import Foundation
import ServiceManagement
import Testing
@testable import ArloAudioRouter

/// Only the pure parts: registering for real would add a login item to this Mac.
struct LaunchAtLoginTests {
    @Test(arguments: [
        ("/Applications/ArloAudioRouter.app", true),
        (NSHomeDirectory() + "/Applications/ArloAudioRouter.app", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/ArloAudioRouter-abc/Build/Products/Debug/ArloAudioRouter.app", false),
        ("/Applications/Utilities/ArloAudioRouter.app", false),
    ])
    func installedMeansDirectlyInApplications(path: String, installed: Bool) {
        #expect(LaunchAtLogin.isInstalled(bundlePath: path) == installed)
    }

    @Test func notesExplainWhatToDo() {
        #expect(LaunchAtLogin.note(status: .enabled, bundlePath: "/Applications/ArloAudioRouter.app") == nil)
        #expect(LaunchAtLogin.note(status: .requiresApproval, bundlePath: "/Applications/ArloAudioRouter.app")?
            .contains("Login Items") == true)
        #expect(LaunchAtLogin.note(status: .notRegistered, bundlePath: "/tmp/build/ArloAudioRouter.app")?
            .contains("install.sh") == true)
    }

    @MainActor @Test func readingTheStatusHasNoSideEffects() {
        let launchAtLogin = LaunchAtLogin()
        launchAtLogin.refresh()
        #expect(launchAtLogin.lastError == nil)
    }
}
