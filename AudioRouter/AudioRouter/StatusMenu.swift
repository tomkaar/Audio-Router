import AppKit
import CoreAudio
import SwiftUI

/// The menu-bar menu: permission status and output devices. Later steps add routes.
///
/// Devices come from `DeviceMonitor`, which updates live; because it's `@Observable`, SwiftUI re-renders the menu
/// whenever `devices` or `defaultOutputUID` change. Permission has no change notification, so it's re-read whenever
/// the menu opens.
struct StatusMenu: View {
    let permission: AudioCapturePermission
    let deviceMonitor: DeviceMonitor
    #if DEBUG
    let debugRoutes: DebugRoutes
    #endif

    var body: some View {
        Group {
            Text("AudioRouter \(AudioRouterApp.version)")

            Divider()

            Section("System Audio Recording") {
                Text(verbatim: permissionLine)
                switch permission.status {
                case .notDetermined:
                    Button("Request Access") { permission.requestIfNeeded() }
                case .denied, .unknown:
                    Button("Open Privacy Settings…") { AudioCapturePermission.openPrivacySettings() }
                case .granted:
                    EmptyView()
                }
            }

            Divider()

            Section("Output Devices") {
                if let error = deviceMonitor.lastError {
                    Text(verbatim: "Error: \(error)")
                }
                ForEach(deviceMonitor.devices) { device in
                    Menu(title(for: device)) {
                        Text(verbatim: "UID: \(device.uid)")
                        Text(verbatim: "\(device.transport) · \(device.outputChannels) ch · ID \(device.objectID)")
                        Button("Copy UID") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(device.uid, forType: .string)
                        }
                    }
                }
            }

            Divider()

            #if DEBUG
            debugSection
            Divider()
            #endif

            Button("Quit AudioRouter") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .onAppear {
            permission.refresh()
        }
    }

    #if DEBUG
    /// TEMPORARY (step 2.2 → removed in 2.8): one route at a time, to check RouteSession by ear.
    @ViewBuilder private var debugSection: some View {
        Section("Debug") {
            if let session = debugRoutes.session {
                Text(verbatim: "Routing \(debugRoutes.label)")
                // Snapshot on menu open: callback count and loudest sample since the last look.
                Text(verbatim: session.stats.snapshot().description)
                Button("Stop Debug Route") { debugRoutes.stop() }
            } else {
                ForEach(DebugRoutes.presets) { preset in
                    Menu("Route \(preset.name) to") {
                        ForEach(deviceMonitor.devices) { device in
                            Button(device.name) {
                                debugRoutes.start(preset, on: device, permission: permission.status)
                            }
                        }
                    }
                }
            }
            if let error = debugRoutes.lastError {
                Text(verbatim: "Error: \(error)")
            }
        }
    }
    #endif

    private var permissionLine: String {
        let label = switch permission.status {
        case .granted: "✓ Granted"
        case .denied: "✗ Denied"
        case .notDetermined: "Not asked yet"
        case .unknown: "Unknown (private API unavailable)"
        }
        let raw = permission.lastPreflightResult.map { "preflight=\($0)" } ?? "preflight unavailable"
        return "\(label)  ·  \(raw)"
    }

    private func title(for device: AudioDevice) -> String {
        device.uid == deviceMonitor.defaultOutputUID ? "\(device.name)  (default)" : device.name
    }
}
