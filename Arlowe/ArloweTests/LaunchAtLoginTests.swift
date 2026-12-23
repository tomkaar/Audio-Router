import Foundation
import ServiceManagement
import Testing
@testable import Arlowe

/// Only the pure parts: registering for real would add a login item to this Mac.
struct LaunchAtLoginTests {
    @Test(arguments: [
        ("/Applications/Arlowe.app", true),
        (NSHomeDirectory() + "/Applications/Arlowe.app", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/Arlowe-abc/Build/Products/Debug/Arlowe.app", false),
        ("/Applications/Utilities/Arlowe.app", false),
    ])
    func installedMeansDirectlyInApplications(path: String, installed: Bool) {
        #expect(LaunchAtLogin.isInstalled(bundlePath: path) == installed)
    }

    @Test func notesExplainWhatToDo() {
        #expect(LaunchAtLogin.note(status: .enabled, bundlePath: "/Applications/Arlowe.app") == nil)
        #expect(LaunchAtLogin.note(status: .requiresApproval, bundlePath: "/Applications/Arlowe.app")?
            .contains("Login Items") == true)
        #expect(LaunchAtLogin.note(status: .notRegistered, bundlePath: "/tmp/build/Arlowe.app")?
            .contains("install.sh") == true)
    }

    @MainActor @Test func readingTheStatusHasNoSideEffects() {
        let launchAtLogin = LaunchAtLogin()
        launchAtLogin.refresh()
        #expect(launchAtLogin.lastError == nil)
    }
}
