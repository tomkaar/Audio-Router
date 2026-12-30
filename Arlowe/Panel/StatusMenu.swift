import AppKit
import ArloweCore
import SwiftUI

/// The menu-bar panel (`MenuBarExtra` in `.window` style, like Control Center): output devices with their levels,
/// routed apps with each destination's level, and notices when something needs the user. Real views, not menu items,
/// so the levels can update live while it's open (a menu would rebuild and flicker) and can become sliders.
///
/// Everything comes from `AppModel`, or from `PanelModel` for what only the panel shows. Their parts are `@Observable`, so SwiftUI re-renders whenever a level, a rule's
/// status, the device list or the playing apps change. Permissions and the login item are read again each time the
/// panel opens. The details for checking how routing works (taps, UIDs, processes) are in the ⋯ menu
/// (`StatusDetailsMenu`).
struct StatusMenu: View {
    let panel: PanelModel
    /// Where settings.json is, for showing it in Finder.
    let settingsFile: URL

    private var model: AppModel { panel.app }
    private var deviceMonitor: AudioDevices { model.devices }

    /// Whether Output Devices and Routed Apps are collapsed (their titles were clicked). Remembered; see `Collapsible`.
    @State private var devicesCollapsed = Collapsible.isCollapsed(.outputDevices)
    @State private var rulesCollapsed = Collapsible.isCollapsed(.routedApps)
    /// The device whose name is a text field right now (right-click ▸ Rename…); nil = none.
    @State private var renamingUID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            updateNotice
            NowPlayingSection(media: panel.media, otherPlayers: panel.shownSystemPlayers,
                              systemPlayers: panel.systemPlayers)
            notices
            devicesSection
            InputDevicesSection(model: model)
            rulesSection
            Divider()
            // System Players, MCP, CLI and Volume Overlay are settings-ish accordions; tighter than the 14 pt rhythm between other sections.
            VStack(alignment: .leading, spacing: 6) {
                SystemPlayersSection(panel: panel)
                MCPSection(model: model)
                CLISection(tool: panel.commandLineTool)
                VolumeOverlaySection(model: model)
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        .onAppear(perform: refresh)
        .onChange(of: devicesCollapsed) { Collapsible.save(devicesCollapsed, .outputDevices) }
        .onChange(of: rulesCollapsed) { Collapsible.save(rulesCollapsed, .routedApps) }
        // The panel is this app's only window that takes focus: it becoming key means it was opened again.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
        // And losing key means it closed: stop asking the players what they're playing, and drop a rename that
        // wasn't finished (it would still be open next time; Esc may close the panel before the field sees it).
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            panel.media.stopPolling()
            panel.systemPlayers.stop()
            renamingUID = nil
        }
    }

    private func refresh() {
        panel.media.startPolling()
        panel.startSystemPlayersIfOn()
        model.permission.refresh()
        model.accessibility.refresh()
        panel.launchAtLogin.refresh()  // the user may have changed it in System Settings
        panel.commandLineTool.refresh()  // or the link, in a terminal
    }

    // MARK: - Header and notices

    private var header: some View {
        // Centered, not on the text baseline: an image has no baseline, so SwiftUI would line up its *bottom* with the
        // text's baseline and Arlowe would sit too high. The title and version keep their shared baseline inside.
        HStack(alignment: .center, spacing: 6) {
            ArloweView(mood: panel.arloweMood)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Arlowe Audio Router").font(.headline)
                Text(verbatim: AppEnvironment.version).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            StatusDetailsMenu(panel: panel)
        }
    }

    /// A newer Arlowe Audio Router on GitHub (see `UpdateChecker`): first thing under the header, in blue, not with the
    /// warnings below.
    @ViewBuilder private var updateNotice: some View {
        if let update = panel.updates.notice {
            Notice(title: "Arlowe Audio Router \(update.version) is available",
                   detail: "You have \(panel.updates.currentVersion). Download it from GitHub and replace the app in Applications.",
                   symbol: "arrow.down.circle.fill", tint: .blue) {
                Button("Download…") { NSWorkspace.shared.open(update.pageURL) }
                Button("Skip This Version") { panel.updates.skip(update.version) }
            }
        }
    }

    /// Only what needs the user: a missing permission, volume keys that aren't ours, an unreadable settings.json.
    @ViewBuilder private var notices: some View {
        let permission = model.permission
        switch permission.status {
        case .granted:
            EmptyView()
        case .notDetermined:
            Notice(title: "System audio recording not allowed yet", detail: "Arlowe Audio Router needs it to route apps.") {
                Button("Allow…") { permission.requestIfNeeded() }
            }
        case .denied, .unknown:
            Notice(title: "System audio recording not allowed", detail: "Arlowe Audio Router needs it to route apps.") {
                Button("Open Privacy Settings…") { AudioCapturePermission.openPrivacySettings() }
            }
        }

        if model.store.activeAudioDevice != nil {
            switch model.volumeKeys {
            case .needsAccessibility:
                Notice(title: "Volume keys need Accessibility",
                       detail: "Until it's granted, the keys change the default output.") {
                    Button("Grant…") { model.accessibility.requestIfNeeded() }
                    Button("Open Settings…") { AccessibilityPermission.openSettings() }
                }
            case .tapFailed:
                Notice(title: "macOS refused the volume key tap",
                       detail: "Remove Arlowe Audio Router from Accessibility and add it again.") {
                    Button("Open Settings…") { AccessibilityPermission.openSettings() }
                }
            case .active, .off:
                EmptyView()
            }
        }

        if let error = model.store.loadError {
            Notice(title: "settings.json couldn't be read", detail: error) {
                Button("Show in Finder") { revealRulesFile() }
            }
        }
        if let error = deviceMonitor.lastError {
            Notice(title: "Output devices couldn't be read", detail: error) {}
        }
    }

    // MARK: - Output devices

    /// The connected outputs, default first. Hidden ones are left out, unless in use: the default output, or the
    /// device the volume keys control (as in Raycast's lists).
    private var shownDevices: [AudioDevice] {
        let defaultUID = deviceMonitor.defaultOutputUID
        let activeUID = model.store.activeAudioDevice?.deviceUID
        let shown = deviceMonitor.devices.filter {
            !model.store.isHidden(deviceUID: $0.uid) || $0.uid == defaultUID || $0.uid == activeUID
        }
        return shown.filter { $0.uid == defaultUID } + shown.filter { $0.uid != defaultUID }
    }

    /// Click the title to hide or show the devices (animated, remembered; see `Collapsible`).
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                CollapsibleTitle(title: "Output Devices", count: shownDevices.count, isCollapsed: $devicesCollapsed)
                Spacer()
                visibilityMenu
                volumeKeysMenu
            }
            CollapsibleContent(isCollapsed: devicesCollapsed) {
                if shownDevices.isEmpty {
                    Text("No output devices").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(shownDevices) { device in
                    deviceRow(device)
                }
            }
        }
    }

    /// The device (icon, name, badges), then its own level: mute button, slider, percentage. A device without a volume
    /// control (often HDMI or DisplayPort: the screen sets the level) gets no slider.
    private func deviceRow(_ device: AudioDevice) -> some View {
        let isDefault = device.uid == deviceMonitor.defaultOutputUID
        let isActive = device.uid == model.store.activeAudioDevice?.deviceUID
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                iconMenu(device)
                DeviceNameLabel(name: device.name, systemName: device.systemName, isEditing: Binding(
                    get: { renamingUID == device.uid },
                    set: { if !$0 { renamingUID = nil } }
                )) { name in
                    Self.perform { try model.setDeviceName(name, uid: device.uid) }
                }
                if isDefault { Badge("Default") }
                if isActive { Badge("Volume Keys", tint: .green) }
                if model.store.isHidden(deviceUID: device.uid) { Badge("Hidden") }
                Spacer(minLength: 0)
            }
            if let level = model.deviceLevel(uid: device.uid) {
                LevelControls(volume: level.volume, muted: level.muted) {
                    Self.perform { try model.toggleDeviceMute(uid: level.deviceUID) }
                } onChange: { volume in
                    Self.perform { try model.setDeviceVolume(volume, uid: level.deviceUID) }
                }
            }
        }
        .font(.callout)
        .contextMenu {
            Button("Rename…") { renamingUID = device.uid }
            if model.store.customName(forDeviceUID: device.uid) != nil {
                Button("Reset to macOS Name (\(device.systemName))") {
                    Self.perform { try model.setDeviceName(nil, uid: device.uid) }
                }
            }
            Divider()
            let hidden = model.store.isHidden(deviceUID: device.uid)
            Button(hidden ? "Show Device" : "Hide Device") {
                Self.perform { try model.setDeviceHidden(!hidden, uid: device.uid) }
            }
        }
    }

    /// The device's icon, which is also a menu (see `DeviceIconMenu`).
    private func iconMenu(_ device: AudioDevice) -> some View {
        DeviceIconMenu(model: model, device: device, automaticSymbol: Self.symbol(for: device.transport))
    }

    /// Which devices the panel (and Raycast, and the widgets) list: a checklist, checked = shown. Unchecking hides
    /// one; a hidden device that's in use (the default output, the volume keys' device) still shows, with its
    /// *Hidden* badge, until it isn't. The eye is crossed out while any device is hidden.
    private var visibilityMenu: some View {
        let choices = Self.visibilityChoices(devices: deviceMonitor.devices, defaultOutputUID: deviceMonitor.defaultOutputUID,
                                             hidden: model.store.hiddenDevices,
                                             unpluggedName: { model.deviceName(uid: $0) })
        return Menu {
            Section("Show in Lists") {
                ForEach(choices, id: \.deviceUID) { choice in
                    Toggle(choice.title, isOn: Binding(
                        get: { choice.isShown },
                        set: { shown in Self.perform { try model.setDeviceHidden(!shown, uid: choice.deviceUID) } }
                    ))
                }
            }
        } label: {
            Image(systemName: model.store.hiddenDevices.isEmpty ? "eye" : "eye.slash")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Which devices are shown")
    }

    /// One line of the Show in Lists menu.
    struct VisibilityChoice: Equatable {
        let deviceUID: String
        let title: String
        let isShown: Bool
    }

    /// Every connected device, the default first (checked unless hidden), then the hidden ones that are unplugged
    /// (unchecked, named by `unpluggedName` (the panel passes `AppModel.deviceName`: the user's name, else the
    /// remembered one), else the hidden entry's own name), so they can be shown again too.
    nonisolated static func visibilityChoices(devices: [AudioDevice], defaultOutputUID: String?,
                                              hidden: [HiddenDevice],
                                              unpluggedName: (String) -> String? = { _ in nil }) -> [VisibilityChoice] {
        let hiddenUIDs = Set(hidden.map(\.deviceUID))
        let defaultFirst = devices.filter { $0.uid == defaultOutputUID } + devices.filter { $0.uid != defaultOutputUID }
        let connected = defaultFirst.map {
            VisibilityChoice(deviceUID: $0.uid, title: $0.name, isShown: !hiddenUIDs.contains($0.uid))
        }
        let unplugged = hidden.filter { hidden in !devices.contains { $0.uid == hidden.deviceUID } }.map {
            VisibilityChoice(deviceUID: $0.deviceUID, title: "\(unpluggedName($0.deviceUID) ?? $0.deviceName ?? $0.deviceUID) (not connected)",
                             isShown: false)
        }
        return connected + unplugged
    }

    /// Volume Keys Control: which device F10/F11/F12 change. The system default (macOS's own behaviour), or one
    /// device (the Active Audio Device, as in Raycast). The device rows' "Volume Keys" badge shows the current one.
    private var volumeKeysMenu: some View {
        let choices = Self.volumeKeysChoices(active: model.store.activeAudioDevice, devices: deviceMonitor.devices,
                                             defaultOutputUID: deviceMonitor.defaultOutputUID,
                                             isHidden: { model.store.isHidden(deviceUID: $0) },
                                             unpluggedName: { model.deviceName(uid: $0) })
        return Menu {
            Section("Volume Keys Control") {
                ForEach(choices, id: \.deviceUID) { choice in
                    Toggle(choice.title, isOn: Binding(
                        get: { choice.isChecked },
                        set: { _ in
                            Self.perform {
                                if let uid = choice.deviceUID {
                                    try model.setActiveAudioDevice(uid: uid)
                                } else {
                                    try model.resetActiveAudioDevice()
                                }
                            }
                        }
                    ))
                }
            }
        } label: {
            Image(systemName: "keyboard")
                .foregroundStyle(model.store.activeAudioDevice == nil ? Color.secondary : Color.green)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Which device the volume keys control")
    }

    /// One line of the Volume Keys Control menu. `deviceUID` nil: the system default output (macOS's own behaviour).
    struct VolumeKeysChoice: Equatable {
        let deviceUID: String?
        let title: String
        let isChecked: Bool
    }

    /// The system default first (checked when no device is set), then the connected devices (the default first), then
    /// the set device if it's unplugged (it stays set, so it's listed and checked). Hidden devices only if in use:
    /// the one set, or the default output.
    nonisolated static func volumeKeysChoices(active: ActiveAudioDevice?, devices: [AudioDevice],
                                              defaultOutputUID: String?,
                                              isHidden: (String) -> Bool,
                                              unpluggedName: (String) -> String? = { _ in nil }) -> [VolumeKeysChoice] {
        let defaultName = devices.first { $0.uid == defaultOutputUID }?.name
        var choices = [VolumeKeysChoice(deviceUID: nil,
                                        title: defaultName.map { "System Default (\($0))" } ?? "System Default",
                                        isChecked: active == nil)]
        let defaultFirst = devices.filter { $0.uid == defaultOutputUID } + devices.filter { $0.uid != defaultOutputUID }
        for device in defaultFirst {
            let isChecked = device.uid == active?.deviceUID
            guard isChecked || device.uid == defaultOutputUID || !isHidden(device.uid) else { continue }
            choices.append(VolumeKeysChoice(deviceUID: device.uid, title: device.name, isChecked: isChecked))
        }
        if let active, !devices.contains(where: { $0.uid == active.deviceUID }) {
            choices.append(VolumeKeysChoice(deviceUID: active.deviceUID,
                                            title: "\(unpluggedName(active.deviceUID) ?? active.deviceName ?? active.deviceUID) (not connected)",
                                            isChecked: true))
        }
        return choices
    }

    /// Runs a change from the panel. A failure (the device was just unplugged, the rule removed from Raycast) is
    /// logged; the panel shows the real state anyway, so a slider springs back and a checkmark stays as it was.
    /// Static so the panel's other sections (Input Devices) share it.
    static func perform(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            Log.app.error("Change from the menu bar panel failed: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated static func symbol(for transport: AudioDevice.Transport) -> String {
        switch transport {
        case .builtIn: "laptopcomputer"
        case .bluetooth, .bluetoothLE: "headphones"
        case .hdmi, .displayPort, .thunderbolt: "display"
        case .airPlay: "airplayaudio"
        case .usb, .virtual, .aggregate, .other: "hifispeaker"
        }
    }

    // MARK: - Routed apps

    /// Click the title to hide or show the apps (animated, remembered; see `Collapsible`).
    private var rulesSection: some View {
        let rules = model.store.rules.values.sorted { ($0.appName ?? $0.bundleID).lowercased() < ($1.appName ?? $1.bundleID).lowercased() }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                CollapsibleTitle(title: "Routed Apps", count: rules.count, isCollapsed: $rulesCollapsed)
                Spacer()
                routeAppMenu
            }
            CollapsibleContent(isCollapsed: rulesCollapsed, spacing: 10) {
                if rules.isEmpty {
                    Text("No apps routed yet. Route one with + above, or with Raycast ▸ Route App Audio.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(rules) { rule in
                    ruleRow(rule)
                }
            }
        }
    }

    /// The app (icon, name, ▶ while playing), its status, then each device it plays on with the app's own level there:
    /// how loud the app is on that device, on top of the device's volume above.
    private func ruleRow(_ rule: Rule) -> some View {
        let isPlaying = model.processes.apps.first { $0.bundleID == rule.bundleID }?.isPlaying == true
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                AppIcon(bundleID: rule.bundleID).frame(width: 20, height: 20)
                Text(verbatim: rule.appName ?? rule.bundleID).lineLimit(1).truncationMode(.tail)
                if isPlaying {
                    Image(systemName: "play.fill").font(.caption2).foregroundStyle(.secondary).help("Playing")
                }
                Spacer(minLength: 8)
                statusBadge(model.router.statuses[rule.bundleID])
                devicesMenu(rule)
            }
            ForEach(rule.destinations, id: \.output) { destination in
                destinationRow(destination, of: rule)
            }
        }
    }

    /// "EarPods", then the app's level there. Dragging plays the new level at once and saves when you let go.
    private func destinationRow(_ destination: Rule.Destination, of rule: Rule) -> some View {
        let bundleID = rule.bundleID
        let output = destination.output
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: model.displayName(of: output))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.secondary)
                // A destination's own trouble, when the rule as a whole is fine (or several have different ones).
                if let status = model.router.destinationStatuses[bundleID]?[output],
                   status != .active, rule.destinations.count > 1 {
                    Text(verbatim: Self.label(for: status)).font(.caption).foregroundStyle(Self.tint(for: status))
                }
                Spacer(minLength: 0)
            }
            LevelControls(volume: destination.volume, muted: destination.muted) {
                Self.perform { try model.toggleDestinationMute(bundleID: bundleID, output: output) }
            } onChange: { volume in
                Self.perform { try model.setDestinationVolume(volume, bundleID: bundleID, output: output) }
            } onEnd: {
                Self.perform { try model.saveDestinationVolume() }
            }
        }
        .font(.callout)
        .padding(.leading, 28)
    }

    /// Which devices the app plays on, as a checklist: check one to add it (at full volume), uncheck to remove it.
    /// Unchecking the last stops routing the app, like "Stop Routing" below. The same as Raycast's Route to ▸.
    private func devicesMenu(_ rule: Rule) -> some View {
        let bundleID = rule.bundleID
        let choices = Self.deviceChoices(for: rule, devices: deviceMonitor.devices,
                                         defaultOutputUID: deviceMonitor.defaultOutputUID,
                                         isHidden: { model.store.isHidden(deviceUID: $0) },
                                         unpluggedName: { model.deviceName(uid: $0) })
        return Menu {
            Section("Play On") {
                ForEach(choices, id: \.output) { choice in
                    Toggle(choice.title, isOn: Binding(
                        get: { choice.isChecked },
                        set: { _ in Self.perform { try model.toggleDestination(bundleID: bundleID, output: choice.output) } }
                    ))
                }
            }
            Divider()
            Button("Stop Routing \(rule.appName ?? bundleID)", role: .destructive) {
                Self.perform { try model.removeRule(bundleID: bundleID) }
            }
        } label: {
            Image(systemName: "hifispeaker.2")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Devices \(rule.appName ?? bundleID) plays on")
    }

    /// One line of an app's device checklist.
    struct DeviceChoice: Equatable {
        let output: Rule.Output
        let title: String
        let isChecked: Bool
    }

    /// An app's device checklist: the system default output, then the connected devices (the default first), then
    /// devices the app plays on that aren't connected (so they can still be removed), named by `unpluggedName` (the
    /// panel passes `AppModel.deviceName`: the user's name, else the remembered one). A hidden device is listed only
    /// if it's in use: the app plays on it, or it's the default output (as in Raycast's Route to ▸). No rule (an app
    /// not routed yet): nothing checked.
    nonisolated static func deviceChoices(for rule: Rule?, devices: [AudioDevice], defaultOutputUID: String?,
                                          isHidden: (String) -> Bool,
                                          unpluggedName: (String) -> String? = { _ in nil }) -> [DeviceChoice] {
        let defaultName = devices.first { $0.uid == defaultOutputUID }?.name
        var choices = [DeviceChoice(output: .systemDefault,
                                    title: defaultName.map { "System Default (\($0))" } ?? "System Default",
                                    isChecked: rule?.destination(for: .systemDefault) != nil)]
        let defaultFirst = devices.filter { $0.uid == defaultOutputUID } + devices.filter { $0.uid != defaultOutputUID }
        for device in defaultFirst {
            let output = Rule.Output.device(uid: device.uid)
            let isChecked = rule?.destination(for: output) != nil
            guard isChecked || device.uid == defaultOutputUID || !isHidden(device.uid) else { continue }
            choices.append(DeviceChoice(output: output, title: device.name, isChecked: isChecked))
        }
        for destination in rule?.destinations ?? [] {
            guard case .device(let uid) = destination.output, !devices.contains(where: { $0.uid == uid }) else { continue }
            choices.append(DeviceChoice(output: destination.output, title: "\(unpluggedName(uid) ?? uid) (not connected)",
                                        isChecked: true))
        }
        return choices
    }

    /// Route an App ▸: the apps making sound (or able to) that have no rule yet, each with the devices to play it on.
    /// Apps that have never played aren't audio clients, so they aren't known here: Raycast lists every installed app.
    private var routeAppMenu: some View {
        let ruled = Set(model.store.rules.keys.map { $0.lowercased() })
        let candidates = model.processes.apps.filter { !ruled.contains($0.bundleID.lowercased()) }
        let playing = candidates.filter(\.isPlaying)
        let silent = candidates.filter { !$0.isPlaying }
        let choices = Self.deviceChoices(for: nil, devices: deviceMonitor.devices,
                                         defaultOutputUID: deviceMonitor.defaultOutputUID,
                                         isHidden: { model.store.isHidden(deviceUID: $0) })
        return Menu {
            Section("Playing Now") {
                if playing.isEmpty {
                    Text("Nothing else playing")
                }
                ForEach(playing) { app in routeSubmenu(app, choices: choices) }
            }
            if !silent.isEmpty {
                Section("Other Audio Apps") {
                    ForEach(silent) { app in routeSubmenu(app, choices: choices) }
                }
            }
            Divider()
            Button("More Apps in Raycast…") { NSWorkspace.shared.open(Self.raycastRouteAppAudio) }
        } label: {
            Image(systemName: "plus.circle")
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Route an app")
    }

    private func routeSubmenu(_ app: AudioApp, choices: [DeviceChoice]) -> some View {
        Menu(app.name) {
            Section("Play On") {
                ForEach(choices, id: \.output) { choice in
                    Button(choice.title) {
                        Self.perform { try model.routeApp(bundleID: app.bundleID, output: choice.output, adding: true) }
                    }
                }
            }
        }
    }

    /// The Raycast extension's Route App Audio command (author and name from its package.json).
    private static let raycastRouteAppAudio = URL(string: "raycast://extensions/tommy_karnstrom/arlowe-audio-router/route-app-audio")!

    @ViewBuilder private func statusBadge(_ status: RuleStatus?) -> some View {
        if let status {
            Badge(Self.label(for: status), tint: Self.tint(for: status))
                .help(status.detailsText)
        } else {
            Badge("…")
        }
    }

    nonisolated static func label(for status: RuleStatus) -> String {
        switch status {
        case .active: "Active"
        case .waitingForApp: "Waiting for App"
        case .deviceMissing: "Device Missing"
        case .noPermission: "No Permission"
        case .sameDevice: "Same Device"
        case .error: "Error"
        }
    }

    nonisolated static func tint(for status: RuleStatus) -> Color {
        switch status {
        case .active: .green
        case .waitingForApp, .sameDevice: .secondary
        case .deviceMissing: .orange
        case .noPermission, .error: .red
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            let launchAtLogin = panel.launchAtLogin
            HStack {
                Text("Launch at Login")
                Spacer()
                Toggle("Launch at Login", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }
            .font(.callout)
            if let note = LaunchAtLogin.note(status: launchAtLogin.status, bundlePath: Bundle.main.bundlePath) {
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if launchAtLogin.status == .requiresApproval {
                Button("Open Login Items Settings…") { launchAtLogin.openLoginItemsSettings() }.controlSize(.small)
            }
            if let error = launchAtLogin.lastError {
                Text(verbatim: "⚠ \(error)").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Show settings.json") { revealRulesFile() }
                Spacer()
                Button("Quit Arlowe Audio Router") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
    }

    /// Selects settings.json in Finder, or opens its folder if there's no file yet (created so there's somewhere to put it).
    private func revealRulesFile() {
        let url = settingsFile
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let folder = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        }
    }
}

// MARK: - Small pieces

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }
}

/// A small capsule label: "Default", "Active", …
struct Badge: View {
    let text: String
    let tint: Color
    init(_ text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(verbatim: text)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// A device's icon, which is also a menu: click it to pick another one (saved in settings.json), or Automatic for the
/// one its transport gives it. A checklist, like the other menus: the current icon is checked. One icon per device:
/// a headset's output and input rows show the same one.
struct DeviceIconMenu: View {
    let model: AppModel
    let device: AudioDevice
    /// The icon when none is picked (from the transport; inputs and outputs have their own sets).
    let automaticSymbol: String

    var body: some View {
        let uid = device.uid
        let picked = model.store.icon(forDeviceUID: uid)
        Menu {
            Section("Icon") {
                Toggle(isOn: Binding(
                    get: { picked == nil },
                    set: { _ in StatusMenu.perform { try model.setDeviceIcon(nil, uid: uid) } }
                )) {
                    Label("Automatic", systemImage: automaticSymbol)
                }
                Divider()
                ForEach(DeviceIcon.allCases, id: \.self) { icon in
                    Toggle(isOn: Binding(
                        get: { picked == icon },
                        set: { _ in StatusMenu.perform { try model.setDeviceIcon(icon, uid: uid) } }
                    )) {
                        Label(icon.title, systemImage: icon.symbol)
                    }
                }
            }
        } label: {
            Image(systemName: picked?.symbol ?? automaticSymbol)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 20)
        .help("Change the icon of \(device.name)")
    }
}

/// A 0…1 slider for a live level. While dragging it shows where the thumb is, not the device's read-back: hardware
/// that rounds to its own steps would otherwise make the thumb jitter under the mouse. Every move is sent, so you hear
/// the change as you drag.
private struct LevelSlider: View {
    let level: Double
    let dimmed: Bool
    let onChange: (Double) -> Void
    /// After the last change of a drag (or click on the track).
    let onEnd: () -> Void
    @State private var dragged: Double?

    var body: some View {
        Slider(
            value: Binding(get: { dragged ?? level }, set: { dragged = $0; onChange($0) }),
            in: 0...1,
            onEditingChanged: { editing in
                guard !editing, dragged != nil else { return }
                dragged = nil
                onEnd()
            }
        )
        .controlSize(.small)
        .opacity(dimmed ? 0.5 : 1)
    }
}

/// A level's controls: mute button (the speaker shows the level, slashed when muted), slider, percentage. A level
/// without a volume control (a device the screen sets) gets "No volume control" instead of a slider; one that can't
/// mute (`muted` nil) gets a disabled button. For an input (`isInput`) the button is a microphone, slashed when
/// muted, and the level is its gain.
struct LevelControls: View {
    let volume: Double?
    let muted: Bool?
    var isInput = false
    let onToggleMute: () -> Void
    let onChange: (Double) -> Void
    var onEnd: () -> Void = {}

    private var symbol: String {
        guard isInput else { return VolumeHUDView.symbol(volume: volume, muted: muted) }
        return muted == true ? "mic.slash" : "mic"
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleMute) {
                Image(systemName: symbol)
                    .frame(width: 20)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .disabled(muted == nil)
            .help(muted == true ? (isInput ? "Unmute Microphone" : "Unmute") : (isInput ? "Mute Microphone" : "Mute"))

            if let volume {
                LevelSlider(level: volume, dimmed: muted == true, onChange: onChange, onEnd: onEnd)
                Text(verbatim: "\(Int((volume * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            } else {
                Text(isInput ? "No input volume control" : "No volume control").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Something that needs the user, with what to do about it.
struct Notice<Actions: View>: View {
    let title: String
    let detail: String?
    /// A warning by default; news (an update) uses its own symbol and colour.
    var symbol = "exclamationmark.triangle.fill"
    var tint: Color = .orange
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.callout.weight(.medium))
                if let detail {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack { actions }.controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// The app's own icon, found by bundle ID; a placeholder if it isn't installed.
struct AppIcon: View {
    let bundleID: String

    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }
}
