import AppKit
import CoreAudio
import SwiftUI

/// The menu-bar menu: permission status and output devices. Later steps add routes.
///
/// Permission status and the device list are re-read whenever the menu opens. Step 2.1 replaces the device part
/// with a `DeviceMonitor` that listens to the HAL and updates automatically when you plug or unplug something.
struct StatusMenu: View {
    let permission: AudioCapturePermission
    let spike: SpikeController

    @State private var devices: [AudioDevice] = []
    @State private var defaultUID: String?
    @State private var loadError: String?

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
                if let loadError {
                    Text("Error: \(loadError)")
                }
                ForEach(devices) { device in
                    Menu(title(for: device)) {
                        Text(verbatim: "UID: \(device.uid)")
                        Text(verbatim: "\(device.transport) · \(device.outputChannels) ch · ID \(device.objectID)")
                        Button("Copy UID") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(device.uid, forType: .string)
                        }
                    }
                }
                Button("Refresh Devices", action: reload)
            }

            Divider()

            spikeSection

            Divider()

            Button("Quit AudioRouter") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .onAppear {
            permission.refresh()
            reload()
        }
    }

    /// TEMPORARY (steps 1.4–1.5): route one candidate app to one device.
    @ViewBuilder private var spikeSection: some View {
        Section("Spike (step 1.4)") {
            if spike.session != nil {
                Text(verbatim: "Routing \(spike.routeDescription)")
                Text(verbatim: spike.statsLine.isEmpty ? "(stats every 2 s)" : spike.statsLine)
                Button("Stop Spike") { spike.stop() }
            } else {
                ForEach(SpikeController.candidates) { candidate in
                    Menu("Route \(candidate.name) to") {
                        ForEach(devices) { device in
                            Button(device.name) { spike.start(candidate, on: device) }
                        }
                    }
                }
                Menu("Route playing processes (by object ID) to") {
                    ForEach(devices) { device in
                        Button(device.name) { spike.startPlayingProcesses(on: device) }
                    }
                }
            }
            if let error = spike.lastError {
                Text(verbatim: "Error: \(error)")
            }
            Button("Log Audio Processes") { spike.logAudioProcesses() }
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
        device.uid == defaultUID ? "\(device.name)  (default)" : device.name
    }

    private func reload() {
        do {
            devices = try AudioDevice.currentOutputDevices()
            defaultUID = try? AudioObjectID.readDefaultOutputDevice().readDeviceUID()
            loadError = nil
        } catch {
            loadError = String(describing: error)
        }
    }
}
