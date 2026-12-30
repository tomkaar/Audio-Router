import AppKit
import ApplicationServices
import ArloweCore
import Observation

/// The Accessibility permission (System Settings ▸ Privacy & Security ▸ Accessibility), which an event tap that
/// *changes* events needs: taking the volume keys away from macOS is changing them (phase 10). Without it,
/// `CGEvent.tapCreate` simply returns nil.
///
/// Unlike System Audio Recording this one has public API:
///   AXIsProcessTrusted()                          read, no prompt
///   AXIsProcessTrustedWithOptions(prompt: true)   read, and if not trusted show the system dialog, which offers to
///                                                 open System Settings (the user flips the switch there)
/// It only says granted or not: there's no "never asked" state to tell apart.
///
/// macOS ties the grant to the app's code signature (bundle ID + team), so rebuilds signed with the same Apple
/// Development identity keep it, like the audio permission.
@MainActor
@Observable
final class AccessibilityPermission: AccessibilityPermissionChecking {
    private(set) var isTrusted: Bool

    @ObservationIgnored private let check: @MainActor () -> Bool
    @ObservationIgnored private let prompt: @MainActor () -> Void

    /// - Parameters: where the status comes from and how to ask. The real API by default; tests pass fixed values (a
    ///   test must never show the system dialog).
    init(check: @escaping @MainActor () -> Bool = { AXIsProcessTrusted() },
         prompt: @escaping @MainActor () -> Void = AccessibilityPermission.showSystemPrompt) {
        self.check = check
        self.prompt = prompt
        self.isTrusted = check()
    }

    /// Re-read without prompting. Polled by AppModel: granting happens in System Settings, which sends no
    /// notification. Assigns only on change (every assignment notifies observers).
    func refresh() {
        let trusted = check()
        guard trusted != isTrusted else { return }
        Log.keys.info("Accessibility: \(trusted ? "granted" : "not granted", privacy: .public)")
        isTrusted = trusted
    }

    /// Shows the system dialog if not trusted. Does nothing if already trusted.
    func requestIfNeeded() {
        refresh()
        guard !isTrusted else { return }
        Log.keys.info("Requesting Accessibility (for the volume keys)")
        prompt()
    }

    /// The real dialog. The option key is spelled out: the `kAXTrustedCheckOptionPrompt` constant is a mutable C
    /// global, which Swift 6 won't let us read from concurrent code.
    private static func showSystemPrompt() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Opens System Settings ▸ Privacy & Security ▸ Accessibility.
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}
