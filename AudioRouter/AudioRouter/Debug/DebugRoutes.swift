#if DEBUG
import Foundation
import Observation

/// TEMPORARY, Debug builds only (step 2.2, removed in step 2.8 once the Router drives routes): start a single route from
/// the menu to check `RouteSession` by ear.
@MainActor
@Observable
final class DebugRoutes {
    struct Preset: Identifiable {
        let name: String
        let target: RouteSession.Target
        var id: String { name }
    }

    static let presets: [Preset] = [
        Preset(name: "Music", target: .bundleIDs(["com.apple.Music"])),
        // Open spike item 1.5d: can one tap hold several bundle IDs?
        Preset(name: "Chrome + Helper", target: .bundleIDs(["com.google.Chrome", "com.google.Chrome.helper"])),
    ]

    private(set) var session: RouteSession?
    private(set) var label = ""
    private(set) var lastError: String?

    func start(_ preset: Preset, on device: AudioDevice, permission: AudioCapturePermissionStatus) {
        stop()
        // The hard rule from spike 1.5g: a tap without permission silences the app everywhere.
        guard permission == .granted else {
            lastError = "Audio capture permission is \(permission.rawValue); not routing"
            return
        }
        do {
            session = try RouteSession(target: preset.target, outputUID: device.uid)
            label = "\(preset.name) → \(device.name)"
            lastError = nil
        } catch {
            lastError = error.description
            Log.routing.error("Debug route failed: \(error.description, privacy: .public)")
        }
    }

    func stop() {
        session?.stop()
        session = nil
        label = ""
    }
}
#endif
