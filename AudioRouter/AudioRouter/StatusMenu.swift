import AppKit
import CoreAudio
import SwiftUI

/// The menu-bar menu: permission, rules with their status, output devices and what's playing.
///
/// Everything comes from `AppModel`. Its parts are `@Observable`, so SwiftUI re-renders the menu whenever a rule's
/// status, the device list or the playing apps change. Permission is also re-read when the menu opens.
/// Rules are edited in rules.json for now (phase 3 adds the socket API, phase 4 the Raycast UI).
struct StatusMenu: View {
    let model: AppModel

    private var permission: AudioCapturePermission { model.permission }
    private var deviceMonitor: DeviceMonitor { model.devices }
    private var processMonitor: ProcessMonitor { model.processes }

    var body: some View {
        Group {
            Text("AudioRouter \(AudioRouterApp.version)")
            Text(verbatim: "API: \(model.apiStatus)")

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

            volumeKeysSection

            rulesSection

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

            launchAtLoginSection

            Divider()

            Button("Quit AudioRouter") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .onAppear {
            permission.refresh()
            model.accessibility.refresh()
            model.launchAtLogin.refresh()  // the user may have changed it in System Settings
        }
    }

    /// A checkmark item, plus a note when it needs approval or when this copy isn't the installed one.
    @ViewBuilder private var launchAtLoginSection: some View {
        let launchAtLogin = model.launchAtLogin
        Toggle("Launch at Login", isOn: Binding(
            get: { launchAtLogin.isEnabled },
            set: { launchAtLogin.setEnabled($0) }
        ))
        if let note = LaunchAtLogin.note(status: launchAtLogin.status, bundlePath: Bundle.main.bundlePath) {
            Text(verbatim: note)
        }
        if launchAtLogin.status == .requiresApproval {
            Button("Open Login Items Settings…") { launchAtLogin.openLoginItemsSettings() }
        }
        if let error = launchAtLogin.lastError {
            Text(verbatim: "⚠ \(error)")
        }
    }

    /// One submenu per rule: "Music → EarPods · active", with the taps behind it.
    /// Only while an active audio device is set: which one, and whether the keys are ours.
    @ViewBuilder private var volumeKeysSection: some View {
        if let active = model.store.activeAudioDevice {
            Section("Volume Keys") {
                Text(verbatim: "Control: \(active.deviceName ?? active.deviceUID)\(model.devices.device(withUID: active.deviceUID) == nil ? " (not connected)" : "")")
                switch model.volumeKeys {
                case .active:
                    Text("Taken from macOS")
                case .needsAccessibility:
                    Text("⚠ Needs Accessibility: the keys still change the default output")
                    Button("Grant Accessibility…") { model.accessibility.requestIfNeeded() }
                    Button("Open Accessibility Settings…") { AccessibilityPermission.openSettings() }
                case .tapFailed:
                    Text("⚠ macOS refused the key tap: remove AudioRouter from Accessibility and add it again")
                    Button("Open Accessibility Settings…") { AccessibilityPermission.openSettings() }
                case .off:
                    EmptyView()
                }
            }
            Divider()
        }
    }

    @ViewBuilder private var rulesSection: some View {
        Section("Rules") {
            if let error = model.store.loadError {
                Text(verbatim: "⚠ \(error)")
            }
            let rules = model.store.rules.values.sorted { ($0.appName ?? $0.bundleID).lowercased() < ($1.appName ?? $1.bundleID).lowercased() }
            if rules.isEmpty {
                Text("No rules yet")
            }
            ForEach(rules) { rule in
                Menu(title(for: rule)) {
                    Text(verbatim: rule.bundleID)
                    switch rule.output {
                    case .device(let uid): Text(verbatim: "Device: \(uid)")
                    case .systemDefault: Text(verbatim: "Device: system default (follows changes)")
                    }
                    Text(verbatim: "Volume: \(Int((rule.volume * 100).rounded()))%\(rule.muted ? " (muted)" : "")")
                    Text(verbatim: "Status: \(model.router.statuses[rule.bundleID]?.description ?? "not reconciled yet")")
                    Text(verbatim: "Learned helpers: \(list(rule.helperBundleIDs))")
                    let taps = model.router.running.filter { $0.key.bundleID == rule.bundleID }.sorted { $0.key < $1.key }
                    if !taps.isEmpty {
                        Divider()
                        ForEach(taps, id: \.key) { key, route in
                            Text(verbatim: "\(key.kind == .bundle ? "Bundle tap" : "Object tap"): \(route.target)")
                        }
                    }
                }
            }
            Button("Show rules.json in Finder") { revealRulesFile() }
        }
    }

    private func title(for rule: Rule) -> String {
        let app = rule.appName ?? rule.bundleID
        let current = rule.output.resolvedUID(defaultOutputUID: deviceMonitor.defaultOutputUID)
            .flatMap { deviceMonitor.device(withUID: $0)?.name }
        let device = switch rule.output {
        case .device: current ?? "missing device"
        case .systemDefault: "default (\(current ?? "none"))"
        }
        let status = switch model.router.statuses[rule.bundleID] {
        case .active: "✓ active"
        case .waitingForApp: "waiting for app"
        case .deviceMissing: "device missing, on default output"
        case .noPermission: "no permission"
        case .error: "⚠ error"
        case nil: "…"
        }
        return "\(app) → \(device)  ·  \(status)\(rule.muted ? "  ·  muted" : "")"
    }

    /// Selects rules.json in Finder, or opens its folder if there's no file yet (created so there's somewhere to put it).
    private func revealRulesFile() {
        let url = model.store.fileURL
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }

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
