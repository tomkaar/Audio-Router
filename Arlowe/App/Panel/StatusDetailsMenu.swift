import AppKit
import SwiftUI

/// The ⋯ menu in the status panel's header: everything the panel leaves out because it's for checking how Arlowe Audio Router
/// works, not for using it. The API socket, the raw permission result, each rule's taps and learned helpers, every
/// device's UID (hidden ones too), and how each audio app's processes were classified.
///
/// A real menu (a SwiftUI `Menu`), not panel rows: it's long lists of text, which a menu shows compactly. It holds no
/// levels, so it doesn't flicker while open (a menu rebuilds when what it shows changes).
struct StatusDetailsMenu: View {
    let model: AppModel

    private var deviceMonitor: DeviceMonitor { model.devices }
    private var processMonitor: ProcessMonitor { model.processes }

    var body: some View {
        Menu {
            Text(verbatim: "API: \(model.apiStatus)")
            Text(verbatim: "System Audio Recording: \(permissionLine)")
            if let active = model.store.activeAudioDevice {
                Text(verbatim: "Volume keys: \(model.deviceName(uid: active.deviceUID, remembered: active.deviceName) ?? active.deviceUID) · \(volumeKeysLine)")
            }
            Text(verbatim: "Updates: \(updatesLine)")
            Button("Check for Updates Now") { Task { await model.updates.checkNow(userInitiated: true) } }
                .disabled(model.updates.isChecking)

            Divider()

            commandLineToolItems

            Divider()

            Menu("Rules") {
                let rules = model.store.rules.values.sorted { ($0.appName ?? $0.bundleID).lowercased() < ($1.appName ?? $1.bundleID).lowercased() }
                if rules.isEmpty {
                    Text("No rules yet")
                }
                ForEach(rules) { rule in
                    Menu(title(for: rule)) { ruleDetails(rule) }
                }
            }
            Menu("Output Devices") {
                ForEach(deviceMonitor.devices) { device in
                    Menu(title(for: device)) {
                        Text(verbatim: "UID: \(device.uid)")
                        Text(verbatim: "\(device.transport) · \(device.outputChannels) ch · ID \(device.objectID)")
                        copyUIDButton(device)
                    }
                }
            }
            inputDevicesMenu
            playingMenu
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Details")
    }

    /// The `arlowe` command: where it stands, then Install (also to point it at this copy) and Uninstall. The `…`:
    /// both ask for the administrator password.
    @ViewBuilder private var commandLineToolItems: some View {
        let tool = model.commandLineTool
        Text(verbatim: "Command line tool: \(commandLineToolLine)")
        // Installing links *this* copy; from a build folder that link breaks with the next clean build.
        if tool.status != .installed, tool.status != .notOurs,
           !LaunchAtLogin.isInstalled(bundlePath: Bundle.main.bundlePath) {
            Text("This copy runs from a build folder: install from the copy in /Applications")
        }
        if let error = tool.lastError {
            Text(verbatim: "⚠ \(error)")
        }
        switch tool.status {
        case .notInstalled, .otherCopy:
            Button(tool.status == .notInstalled ? "Install Command Line Tool…" : "Point arlowe at This Copy…") {
                Task { await tool.install() }
            }
            .disabled(tool.isWorking || !tool.isAvailable)
        case .installed, .notOurs:
            EmptyView()
        }
        switch tool.status {
        case .installed, .otherCopy:
            Button("Uninstall Command Line Tool…") { Task { await tool.uninstall() } }
                .disabled(tool.isWorking)
        case .notInstalled, .notOurs:
            EmptyView()
        }
    }

    /// "installed (arlowe)", "not installed", or the warning when the link points elsewhere.
    private var commandLineToolLine: String {
        switch model.commandLineTool.status {
        case .notInstalled: "not installed"
        case .installed: "installed (\(CommandLineTool.linkPath))"
        case .otherCopy(let path):
            "\(CommandLineTool.linkPath) points at another copy (\(path)\(FileManager.default.fileExists(atPath: path) ? "" : ", gone"))"
        case .notOurs: "\(CommandLineTool.linkPath) is another program, left alone"
        }
    }

    /// "up to date (checked 14:02)", "0.4.0 available", "checking…", or why the last check failed.
    private var updatesLine: String {
        let updates = model.updates
        if updates.isChecking { return "checking…" }
        guard let checked = updates.lastChecked else { return "not checked yet" }
        let time = checked.formatted(date: .omitted, time: .shortened)
        if let error = updates.lastError { return "\(error) (\(time))" }
        if let available = updates.available {
            let skipped = available.version == updates.skippedVersion ? ", skipped" : ""
            return "\(available.version) available\(skipped) (checked \(time))"
        }
        return "up to date (checked \(time))"
    }

    /// A rule's bundle ID, status, one line per destination (main first), learned helpers and running taps.
    @ViewBuilder private func ruleDetails(_ rule: Rule) -> some View {
        Text(verbatim: rule.bundleID)
        Text(verbatim: "Status: \(model.router.statuses[rule.bundleID]?.description ?? "not reconciled yet")")
        Divider()
        ForEach(rule.destinations, id: \.output) { destination in
            let status = model.router.destinationStatuses[rule.bundleID]?[destination.output]
            Text(verbatim: "→ \(model.displayName(of: destination.output)) · \(Int((destination.volume * 100).rounded()))%\(destination.muted ? " muted" : "") · \(status.map(\.detailsText) ?? "…")")
        }
        Divider()
        Text(verbatim: "Learned helpers: \(list(rule.helperBundleIDs))")
        let taps = model.router.running.filter { $0.key.bundleID == rule.bundleID }.sorted { $0.key < $1.key }
        ForEach(taps, id: \.key) { key, route in
            Text(verbatim: "\(key.kind == .bundle ? "Bundle tap" : "Object tap") → \(model.displayName(of: key.output)): \(route.target)")
        }
    }

    /// Playing apps, each with how its processes were classified (what the Router will tap). Apps that are audio
    /// clients but silent sit in one submenu, handy to check Chrome's helpers while paused.
    @ViewBuilder private var playingMenu: some View {
        Menu("Playing Now") {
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
                Divider()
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

    /// "Music → EarPods + 1 more  ·  ✓ active": the main destination, how many others, the rule's status.
    private func title(for rule: Rule) -> String {
        let app = rule.appName ?? rule.bundleID
        let extras = rule.extraDestinations.count
        let more = extras > 0 ? " + \(extras) more" : ""
        // For a whole rule, "device missing" means no destination can play, so the app plays untapped where it would
        // anyway. (For one destination it doesn't: the others keep the app tapped.)
        let status = switch model.router.statuses[rule.bundleID] {
        case .deviceMissing: "device missing, on default output"
        case let status?: status.detailsText
        case nil: "…"
        }
        return "\(app) → \(model.displayName(of: rule.output))\(more)  ·  \(status)\(rule.muted ? "  ·  muted" : "")"
    }

    /// Every input device, the default marked; Use as Input for checking 12.2 by hand (the panel gets its own way
    /// to pick the input in 12.5).
    private var inputDevicesMenu: some View {
        Menu("Input Devices") {
            if deviceMonitor.inputDevices.isEmpty {
                Text("No input devices")
            }
            ForEach(deviceMonitor.inputDevices) { device in
                let isDefault = device.uid == deviceMonitor.defaultInputUID
                Menu(device.name + (isDefault ? "  (default)" : "")) {
                    Text(verbatim: "UID: \(device.uid)")
                    Text(verbatim: "\(device.transport) · \(device.inputChannels) ch in · ID \(device.objectID)")
                    copyUIDButton(device)
                    Button("Use as Input") { useAsInput(device.uid) }
                        .disabled(isDefault)
                }
            }
        }
    }

    private func useAsInput(_ uid: String) {
        do {
            try deviceMonitor.setDefaultInput(uid: uid)
        } catch {
            Log.devices.error("Use as Input failed: \(error.description, privacy: .public)")
        }
    }

    private func copyUIDButton(_ device: AudioDevice) -> some View {
        Button("Copy UID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(device.uid, forType: .string)
        }
    }

    private func title(for device: AudioDevice) -> String {
        var title = device.name
        if device.uid == deviceMonitor.defaultOutputUID { title += "  (default)" }
        if model.store.isHidden(deviceUID: device.uid) { title += "  (hidden)" }
        return title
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
        let permission = model.permission
        let label = switch permission.status {
        case .granted: "✓ granted"
        case .denied: "✗ denied"
        case .notDetermined: "not asked yet"
        case .unknown: "unknown (private API unavailable)"
        }
        let raw = permission.lastPreflightResult.map { "preflight=\($0)" } ?? "preflight unavailable"
        return "\(label) · \(raw)"
    }

    private var volumeKeysLine: String {
        switch model.volumeKeys {
        case .active: "taken from macOS"
        case .needsAccessibility: "needs Accessibility"
        case .tapFailed: "macOS refused the key tap"
        case .off: "off"
        }
    }
}

extension RuleStatus {
    /// The status in the details menu: "✓ active", "waiting for app", …
    var detailsText: String {
        switch self {
        case .active: "✓ active"
        case .waitingForApp: "waiting for app"
        case .deviceMissing: "device missing"
        case .noPermission: "no permission"
        case .sameDevice: "same device as above, plays once"
        case .error(let message): "⚠ \(message)"
        }
    }
}

extension AppModel {
    /// A destination's device by name ("default (MacBook Pro Speakers)" when it follows the default), or its UID while
    /// it isn't connected.
    func displayName(of output: Rule.Output) -> String {
        let current = output.resolvedUID(defaultOutputUID: devices.defaultOutputUID)
        let name = current.flatMap { devices.device(withUID: $0)?.name }
        return switch output {
        case .device(let uid): name ?? "\(deviceName(uid: uid) ?? uid) (not connected)"
        case .systemDefault: "default (\(name ?? "none"))"
        }
    }
}
