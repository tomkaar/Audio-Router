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
                    Text(verbatim: "Status: \(model.router.statuses[rule.bundleID]?.description ?? "not reconciled yet")")
                    Divider()
                    // One line per destination, main first: device, level, and how that route is doing.
                    ForEach(rule.destinations, id: \.output) { destination in
                        let status = model.router.destinationStatuses[rule.bundleID]?[destination.output]
                        Text(verbatim: "→ \(name(of: destination.output)) · \(Int((destination.volume * 100).rounded()))%\(destination.muted ? " muted" : "") · \(status.map(statusText) ?? "…")")
                    }
                    Divider()
                    Text(verbatim: "Learned helpers: \(list(rule.helperBundleIDs))")
                    let taps = model.router.running.filter { $0.key.bundleID == rule.bundleID }.sorted { $0.key < $1.key }
                    ForEach(taps, id: \.key) { key, route in
                        Text(verbatim: "\(key.kind == .bundle ? "Bundle tap" : "Object tap") → \(name(of: key.output)): \(route.target)")
                    }
                }
            }
            Button("Show rules.json in Finder") { revealRulesFile() }
        }
    }

    /// A destination's device by name ("default (MacBook Pro Speakers)" when it follows the default), or its UID while
    /// it isn't connected.
    private func name(of output: Rule.Output) -> String {
        let current = output.resolvedUID(defaultOutputUID: deviceMonitor.defaultOutputUID)
        let name = current.flatMap { deviceMonitor.device(withUID: $0)?.name }
        return switch output {
        case .device(let uid): name ?? "\(uid) (not connected)"
        case .systemDefault: "default (\(name ?? "none"))"
        }
    }

    /// "Music → EarPods + 1 more  ·  ✓ active": the main destination, how many others, the rule's status.
    private func title(for rule: Rule) -> String {
        let app = rule.appName ?? rule.bundleID
        let extras = rule.extraDestinations.count
        let more = extras > 0 ? " + \(extras) more" : ""
        // For a whole rule, "device missing" means no destination can play, so the app plays untapped where it would
        // anyway. (For one destination it doesn't: the others keep the app tapped.)
        let status = switch model.router.statuses[rule.bundleID] {
        case .deviceMissing: "device missing, on default output"
        case let status?: statusText(status)
        case nil: "…"
        }
        return "\(app) → \(name(of: rule.output))\(more)  ·  \(status)\(rule.muted ? "  ·  muted" : "")"
    }

    private func statusText(_ status: RuleStatus) -> String {
        switch status {
        case .active: "✓ active"
        case .waitingForApp: "waiting for app"
        case .deviceMissing: "device missing"
        case .noPermission: "no permission"
        case .sameDevice: "same device as above, plays once"
        case .error(let message): "⚠ \(message)"
        }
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
