import AppKit
import CoreAudio
import SwiftUI

/// The menu-bar menu: permission status, output devices and what's playing. Later steps add routes.
///
/// Devices come from `DeviceMonitor`, which updates live; because it's `@Observable`, SwiftUI re-renders the menu
/// whenever `devices` or `defaultOutputUID` change. `ProcessMonitor` works the same way for "Playing Now". Permission has no change notification, so it's re-read whenever
/// the menu opens.
struct StatusMenu: View {
    let permission: AudioCapturePermission
    let deviceMonitor: DeviceMonitor
    let processMonitor: ProcessMonitor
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

            playingSection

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

    /// Playing apps, each with a submenu showing how its processes were classified (what the Router will tap).
    /// Apps that are audio clients but silent sit in one submenu, handy to check Chrome's helpers while paused.
    @ViewBuilder private var playingSection: some View {
        Section("Playing Now") {
            if let error = processMonitor.lastError {
                Text(verbatim: "Error: \(error)")
            }
            let playing = processMonitor.playingApps
            if playing.isEmpty {
                Text("Nothing playing")
            }
            ForEach(playing) { app in
                Menu(title(for: app)) { appDetails(app) }
            }
            let silent = processMonitor.apps.filter { !$0.isPlaying }
            if !silent.isEmpty {
                Menu("Other Audio Clients (\(silent.count))") {
                    ForEach(silent) { app in
                        Menu(app.name) { appDetails(app) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func appDetails(_ app: AudioApp) -> some View {
        Text(verbatim: app.bundleID)
        Text(verbatim: "Owned helpers (bundle tap): \(list(app.ownedHelperBundleIDs))")
        Text(verbatim: "Shared helpers (object tap): \(list(app.sharedHelperObjectIDs.map { "#\($0)" }))")
        Divider()
        ForEach(app.members, id: \.process.objectID) { member in
            Text(verbatim: line(for: member))
        }
    }

    private func title(for app: AudioApp) -> String {
        app.playingVia.isEmpty ? app.name : "\(app.name)  (via \(app.playingVia.joined(separator: ", ")))"
    }

    private func line(for member: AudioApp.Member) -> String {
        let role = switch member.role {
        case .main: "main"
        case .ownedHelper: "owned"
        case .sharedHelper: "shared"
        }
        let state = member.process.isPlaying ? "▶" : "·"
        return "\(state) \(member.process.label)  · pid \(member.process.pid) · #\(member.process.objectID) · \(role)"
    }

    private func list(_ items: [String]) -> String {
        items.isEmpty ? "none" : items.joined(separator: ", ")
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
