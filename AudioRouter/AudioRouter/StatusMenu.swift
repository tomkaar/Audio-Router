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

            Button("Quit AudioRouter") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .onAppear {
            permission.refresh()
        }
    }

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
