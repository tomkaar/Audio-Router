import AppKit
import CoreAudio
import SwiftUI

/// The menu-bar menu. For now it shows output devices; later steps add permission status and routes.
///
/// The list loads when the menu appears and on "Refresh Devices". Step 2.1 replaces this with a `DeviceMonitor` that
/// listens to the HAL and updates automatically when you plug or unplug something.
struct StatusMenu: View {
    @State private var devices: [AudioDevice] = []
    @State private var defaultUID: String?
    @State private var loadError: String?

    var body: some View {
        Group {
            Text("AudioRouter \(AudioRouterApp.version)")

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

            Button("Quit AudioRouter") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .onAppear(perform: reload)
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
