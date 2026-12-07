import Foundation
import ServiceManagement
import Testing
@testable import AudioRouter

/// Only the pure parts: registering for real would add a login item to this Mac.
struct LaunchAtLoginTests {
    @Test(arguments: [
        ("/Applications/AudioRouter.app", true),
        (NSHomeDirectory() + "/Applications/AudioRouter.app", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/AudioRouter-abc/Build/Products/Debug/AudioRouter.app", false),
        ("/Applications/Utilities/AudioRouter.app", false),
    ])
    func installedMeansDirectlyInApplications(path: String, installed: Bool) {
        #expect(LaunchAtLogin.isInstalled(bundlePath: path) == installed)
    }

    @Test func notesExplainWhatToDo() {
        #expect(LaunchAtLogin.note(status: .enabled, bundlePath: "/Applications/AudioRouter.app") == nil)
        #expect(LaunchAtLogin.note(status: .requiresApproval, bundlePath: "/Applications/AudioRouter.app")?
            .contains("Login Items") == true)
        #expect(LaunchAtLogin.note(status: .notRegistered, bundlePath: "/tmp/build/AudioRouter.app")?
            .contains("install.sh") == true)
    }

    @MainActor @Test func readingTheStatusHasNoSideEffects() {
        let launchAtLogin = LaunchAtLogin()
        launchAtLogin.refresh()
        #expect(launchAtLogin.lastError == nil)
    }
}
