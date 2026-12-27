import CoreAudio
import Foundation
import Observation

/// The whole app in one object: permission, monitors, rules and the Router, and the wiring that keeps routes in line
/// with them. The menu (and in phase 3 the socket API) read from here.
///
/// **What triggers a reconcile.** `reconcileAndTrack()` reads every Router input inside `withObservationTracking`, the
/// mechanism SwiftUI uses to know when to re-render. Any later change to one of those values (a rule saved, a device
/// unplugged, Safari starting to play, permission flipped) calls `onChange` once; we schedule a reconcile, which reads
/// the inputs again and so registers for the next change.
///
/// That also coalesces bursts for free: `onChange` fires on the *first* change only, and the scheduled reconcile runs
/// after the current main-actor work, by which time all the changes of that burst are in.
///
/// Permission is the one input without a change notification, so it's re-read on a timer. `refresh()` only assigns
/// when the value changes, so the timer doesn't cause reconciles of its own.
@MainActor
@Observable
final class AppModel {
    let permission: AudioCapturePermission
    let devices: DeviceMonitor
    let processes: ProcessMonitor
    let store: RulesStore
    let router: Router
    /// The default output's own volume and mute (the macOS slider). Not part of routing; the API reads and sets it.
    @ObservationIgnored let systemVolume: any DeviceVolumeControl
    /// The active audio device's own volume and mute (phase 10): what the volume keys change while one is set.
    /// Its target follows `store.activeAudioDevice` (see `trackActiveAudioDevice`).
    @ObservationIgnored let activeDeviceVolume: any DeviceVolumeControl
    /// Every connected output device's own volume and mute, by UID: the levels in the API's device list. One watcher
    /// per device (it listens, so changes made anywhere show up live), kept in step with the device list by
    /// `trackDeviceVolumes`. Observed on purpose: a watcher appearing for a newly plugged device must trigger a fresh
    /// state event, or the device would show without its level until something else changed.
    private(set) var deviceVolumes: [String: any DeviceVolumeControl] = [:]
    @ObservationIgnored private let makeDeviceVolume: @MainActor (DeviceVolumeTarget) -> any DeviceVolumeControl
    /// Every connected input device's own gain and mute, by UID (phase 12), like `deviceVolumes` for outputs. A device
    /// with a mic and a speaker has one watcher in each.
    private(set) var inputVolumes: [String: any DeviceVolumeControl] = [:]
    @ObservationIgnored private let makeInputVolume: @MainActor (String) -> any DeviceVolumeControl
    /// Subscribers of `GET /v1/events`. Created lazily: its snapshot closure needs `self`.
    @ObservationIgnored private(set) lazy var stateEvents = StateEvents { [unowned self] in self.encodedStateForAPI() }
    /// Accessibility, which taking over the volume keys needs (phase 10).
    let accessibility: AccessibilityPermission
    /// Takes the volume keys while an active audio device is set; see `trackVolumeKeys`.
    @ObservationIgnored let keyTap: any VolumeKeyTapping
    /// Our volume overlay, shown on every key we take (macOS doesn't show its own for those).
    @ObservationIgnored let hud: any VolumeHUDPresenting
    /// Whether the volume keys are ours right now, or why not. For the menu and the API.
    private(set) var volumeKeys: VolumeKeysStatus = .off
    /// The login item toggle. Not part of routing; here so the menu finds everything in one place.
    let launchAtLogin = LaunchAtLogin()
    /// The `arlowe` link in /usr/local/bin, for the ⋯ menu's Install Command Line Tool item. Not part of routing.
    let commandLineTool = CommandLineTool()
    /// What Spotify and Music are playing, for the panel's "Currently Playing" section. Not part of routing; the
    /// panel starts and stops its polling.
    let media: MediaSessionManager
    /// What every other app plays, if the user turned that on; see AppModel+SystemPlayers. The panel starts and stops
    /// it, like `media`.
    let systemPlayers: SystemPlayers
    /// Browsers connected through the extension's native messaging host, and what their tabs play (phase 13). Filled
    /// by the API (`/v1/browsers/…`, BrowserRoutes.swift); the panel shows them in a later step.
    let browsers = BrowserSessions()
    /// The tabs' artwork for the panel's browser sections, downloaded once per address.
    let browserArtwork = BrowserArtwork()
    /// Whether a newer Arlowe Audio Router is on GitHub, for the panel's notice. Started by the app (not under tests).
    let updates: UpdateChecker
    /// The HTTP API on the Unix socket (routes in Server/APIRoutes.swift). nil when disabled (tests).
    @ObservationIgnored private(set) var server: SocketServer?
    /// Whether the API is up. A value, not text, so Arlowe's mood can tell starting from failed (see AppModel+Mood).
    private(set) var apiState: APIState = .notStarted
    /// One line for the menu: where the API listens, or why it doesn't.
    var apiStatus: String { apiState.description }

    @ObservationIgnored private var permissionPolling: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false
    /// How many reconciles have run. For tests and logs.
    @ObservationIgnored private(set) var reconcileCount = 0

    init(
        permission: AudioCapturePermission = AudioCapturePermission(),
        store: RulesStore = RulesStore(),
        backend: any AudioBackend = CoreAudioBackend(),
        systemVolume: any DeviceVolumeControl = CoreAudioDeviceVolume(target: .systemDefault),
        activeDeviceVolume: any DeviceVolumeControl = CoreAudioDeviceVolume(target: nil),
        accessibility: AccessibilityPermission = AccessibilityPermission(),
        keyTap: any VolumeKeyTapping = CGEventVolumeKeyTap(),
        hud: any VolumeHUDPresenting = VolumeHUDController(),
        media: MediaSessionManager = MediaSessionManager(),
        systemPlayers: SystemPlayers = SystemPlayers(),
        updates: UpdateChecker = UpdateChecker(),
        deviceVolume: @escaping @MainActor (DeviceVolumeTarget) -> any DeviceVolumeControl = { CoreAudioDeviceVolume(target: $0) },
        inputVolume: @escaping @MainActor (String) -> any DeviceVolumeControl = {
            CoreAudioDeviceVolume(target: .device(uid: $0), scope: .input)
        },
        writeDefaultInput: @escaping @MainActor (AudioDeviceID) throws -> Void = DeviceMonitor.writeDefaultInputToHAL,
        writeDefaultOutput: @escaping @MainActor (AudioDeviceID) throws -> Void = DeviceMonitor.writeDefaultOutputToHAL,
        socketURL: URL? = SocketServer.defaultSocketURL
    ) {
        self.hud = hud
        self.media = media
        self.systemPlayers = systemPlayers
        self.updates = updates
        self.makeDeviceVolume = deviceVolume
        self.makeInputVolume = inputVolume
        self.permission = permission
        self.accessibility = accessibility
        self.keyTap = keyTap
        self.systemVolume = systemVolume
        self.activeDeviceVolume = activeDeviceVolume
        // Devices carry the user's names. Read from the store each time, so observers of `devices` see renames too.
        self.devices = DeviceMonitor(customName: { [store] uid in store.customName(forDeviceUID: uid) },
                                     writeDefaultInput: writeDefaultInput, writeDefaultOutput: writeDefaultOutput)
        self.processes = ProcessMonitor()
        self.store = store
        // Learned helpers go straight into the rule. Saving changes `store.rules`, which triggers the next reconcile;
        // that one plans the identical tap (RoutePlan merges the same way), so nothing is rebuilt twice.
        self.router = Router(backend: backend) { [store] bundleID, helperIDs in
            do {
                try store.addHelperBundleIDs(helperIDs, toRuleFor: bundleID)
            } catch {
                Log.routing.error("Couldn't save learned helpers for \(bundleID, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        // These two last: their handlers capture `self`, which Swift only allows once every stored property is set.
        keyTap.handler = { [weak self] press in self?.handleVolumeKey(press) ?? false }
        // `weak`: the server must not keep the model alive (the model owns the server).
        self.server = socketURL.map { url in
            SocketServer(socketURL: url) { [weak self] request in
                self?.handleAPI(request) ?? .error(.internalServerError, code: "shutting_down", message: "Arlowe Audio Router is quitting")
            }
        }
    }

    /// The startup sequence (rules were loaded by `RulesStore.init`; the orphan sweep ran before this, see the app).
    /// - Parameters:
    ///   - requestPermission: show the system prompt if never asked. Off under tests.
    ///   - permissionPollInterval: how often to re-read the permission; nil turns polling off (tests).
    func start(requestPermission: Bool = true, permissionPollInterval: Duration? = .seconds(5)) {
        guard !isStarted else { return }
        isStarted = true

        if requestPermission { permission.requestIfNeeded() }
        devices.start()
        processes.start()
        Log.app.info("Starting with \(self.store.rules.count) rule(s), permission \(self.permission.status.rawValue, privacy: .public)")
        reconcileAndTrack()
        trackActiveAudioDevice()
        trackVolumeKeys()
        trackDeviceVolumes()
        trackInputVolumes()
        trackRuledDeviceNames()
        startServer()

        if let interval = permissionPollInterval {
            permissionPolling = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    self?.permission.refresh()
                    self?.accessibility.refresh()
                }
            }
        }
    }

    /// Stops every route and all listening. Called at quit (via `Shutdown`).
    func stop() {
        guard isStarted else { return }
        isStarted = false
        permissionPolling?.cancel()
        permissionPolling = nil
        keyTap.stop()             // first: the keys must never stay taken by a quitting app
        media.stopPolling()
        systemPlayers.stop()
        updates.stop()
        stateEvents.finishAll()   // end open event streams cleanly before the server closes their connections
        browsers.finishAll()      // the browser hosts' commands streams too: they reconnect to the next Arlowe Audio Router
        server?.stop()
        router.stopAll()
        deviceVolumes = [:]  // dropping the watchers removes their listeners
        inputVolumes = [:]
        devices.stop()
        processes.stop()
    }

    /// Everything the Router decides from, read from the live objects.
    var inputs: RouterInputs {
        RouterInputs(
            permission: permission.status,
            rules: store.rules.values.sorted { $0.bundleID < $1.bundleID },
            deviceUIDs: Set(devices.systemDevices.map(\.uid)),  // not `devices`: a rename isn't a reason to reconcile
            defaultOutputUID: devices.defaultOutputUID,
            apps: processes.apps
        )
    }

    /// Reconciles right away, without waiting for the observation-triggered one. For the API: a `PUT` should answer
    /// with the rule's real status. The tracked reconcile still runs afterwards and finds nothing to change.
    func reconcileNow() {
        guard isStarted else { return }
        reconcileCount += 1
        router.reconcile(inputs)
    }

    // MARK: - Private

    /// Last in the startup sequence: by the time Raycast can ask, the state it gets back is already reconciled.
    private func startServer() {
        guard let server else { return }
        Task {
            do {
                try await server.start()
                apiState = .listening(socket: server.socketURL.lastPathComponent)
            } catch {
                apiState = .failed(String(describing: error))
                Log.api.error("API not available: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Points `activeDeviceVolume` at the saved active audio device right away, without waiting for the
    /// observation-triggered update. For the API, like `reconcileNow`: a `PUT` should answer with the new device's
    /// volume. The tracked update still runs afterwards and finds nothing to change.
    func applyActiveAudioDeviceNow() {
        let target = store.activeAudioDevice.map { DeviceVolumeTarget.device(uid: $0.deviceUID) }
        if activeDeviceVolume.target != target { activeDeviceVolume.target = target }
    }

    /// Keeps `activeDeviceVolume` pointed at the saved active audio device, now and after every change of it. The
    /// same observation pattern as `reconcileAndTrack`, for one value.
    private func trackActiveAudioDevice() {
        guard isStarted else { return }
        withObservationTracking {
            applyActiveAudioDeviceNow()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackActiveAudioDevice() }
        }
    }

    /// One device-volume watcher per connected output device, now and after every change of the device list: a new
    /// device gets one, an unplugged device's is dropped, the others are kept (so their listeners aren't rebuilt).
    private func trackDeviceVolumes() {
        guard isStarted else { return }
        let uids = withObservationTracking {
            devices.systemDevices.map(\.uid)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackDeviceVolumes() }
        }
        if let updated = Self.watchers(deviceVolumes, for: uids, make: { makeDeviceVolume(.device(uid: $0)) }) {
            deviceVolumes = updated
        }
    }

    /// The same for inputs: one gain-and-mute watcher per connected input device.
    private func trackInputVolumes() {
        guard isStarted else { return }
        let uids = withObservationTracking {
            devices.systemInputDevices.map(\.uid)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackInputVolumes() }
        }
        if let updated = Self.watchers(inputVolumes, for: uids, make: makeInputVolume) {
            inputVolumes = updated
        }
    }

    /// Remembers macOS's name for every connected device a rule plays on, now and after every change of the rules or
    /// the device list, so a rule to an unplugged device can still be named (settings.json `deviceSettings`, see
    /// `RulesStore.rememberNames`). Covers rules from anywhere (panel, API, a hand-edited file), rules saved before
    /// this existed (filled in at launch, for the devices that are connected), and a device macOS renames.
    ///
    /// The names are worked out inside the tracking and saved outside it, so the save (which changes
    /// `deviceSettings`) isn't itself a reason to run again. A slider drag changes `rules` many times a second; each
    /// run then finds the same names and doesn't write.
    private func trackRuledDeviceNames() {
        guard isStarted else { return }
        let names = withObservationTracking {
            Self.ruledDeviceNames(rules: store.rules.values, devices: devices.systemDevices)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackRuledDeviceNames() }
        }
        do {
            try store.rememberNames(names)
        } catch {
            Log.rules.error("Couldn't remember device names: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// macOS's name (`systemName`, not the user's) of each connected device the rules play on, once per device, in a
    /// stable order (by app, then the rule's destinations in order): new entries land in the file in the same order
    /// every time. Devices that aren't connected are left out (their name isn't known now; a remembered one stays).
    nonisolated static func ruledDeviceNames(rules: some Collection<Rule>,
                                             devices: [AudioDevice]) -> [(deviceUID: String, deviceName: String)] {
        var seen: Set<String> = []
        return rules.sorted { $0.bundleID < $1.bundleID }
            .flatMap { $0.destinations.compactMap(\.output.deviceUID) }
            .filter { seen.insert($0).inserted }
            .compactMap { uid in devices.first { $0.uid == uid }.map { (deviceUID: uid, deviceName: $0.systemName) } }
    }

    /// One watcher per UID: the ones still connected are kept (so their listeners aren't rebuilt), new devices get
    /// one, unplugged ones are dropped. nil if the set of devices didn't change (the watchers aren't Equatable; the
    /// set tells whether anything changed, and assigning only then saves an event).
    private static func watchers(_ current: [String: any DeviceVolumeControl], for uids: [String],
                                 make: (String) -> any DeviceVolumeControl) -> [String: any DeviceVolumeControl]? {
        var updated = current.filter { uids.contains($0.key) }
        for uid in uids where updated[uid] == nil {
            updated[uid] = make(uid)
        }
        return Set(updated.keys) == Set(current.keys) ? nil : updated
    }

    /// A connected device's own level, live. nil while its watcher is still resolving it (it would read another
    /// device's level, or nothing), or if it isn't connected.
    func deviceLevel(uid: String) -> DeviceVolume? {
        deviceVolumes[uid]?.current.flatMap { $0.deviceUID == uid ? $0 : nil }
    }

    /// The menu bar panel's device slider. Also unmutes a muted device, as macOS's own slider does: dragging and still
    /// hearing nothing would look broken. (The API keeps the two apart; there the client decides.)
    func setDeviceVolume(_ volume: Double, uid: String) throws(DeviceVolumeError) {
        guard let watcher = deviceVolumes[uid], let level = deviceLevel(uid: uid) else {
            throw .noDevice("\(uid) isn't connected")
        }
        try watcher.setVolume(min(max(volume, 0), 1))
        if level.muted == true { try watcher.setMuted(false) }
    }

    /// The menu bar panel's mute button next to a device's slider.
    func toggleDeviceMute(uid: String) throws(DeviceVolumeError) {
        guard let watcher = deviceVolumes[uid], let level = deviceLevel(uid: uid) else {
            throw .noDevice("\(uid) isn't connected")
        }
        guard let muted = level.muted else { throw .unsupported("\(level.deviceName) can't mute") }
        try watcher.setMuted(!muted)
    }

    // MARK: - Inputs (phase 12)

    /// A connected input's own gain and mute, live. nil while its watcher is still resolving it, or if it isn't
    /// connected.
    func inputLevel(uid: String) -> DeviceVolume? {
        inputVolumes[uid]?.current.flatMap { $0.deviceUID == uid ? $0 : nil }
    }

    /// Sets an input's gain. Unlike an output's slider this never unmutes: turning a muted mic up must not start
    /// sending your voice; unmuting is always its own, deliberate step.
    func setInputVolume(_ volume: Double, uid: String) throws(DeviceVolumeError) {
        guard let watcher = inputVolumes[uid], inputLevel(uid: uid) != nil else {
            throw .noDevice("\(uid) isn't connected")
        }
        try watcher.setVolume(min(max(volume, 0), 1))
    }

    func setInputMuted(_ muted: Bool, uid: String) throws(DeviceVolumeError) {
        guard let watcher = inputVolumes[uid], let level = inputLevel(uid: uid) else {
            throw .noDevice("\(uid) isn't connected")
        }
        guard level.muted != nil else { throw .unsupported("\(level.deviceName) can't mute") }
        try watcher.setMuted(muted)
    }

    func toggleInputMute(uid: String) throws(DeviceVolumeError) {
        guard let level = inputLevel(uid: uid) else { throw .noDevice("\(uid) isn't connected") }
        guard let muted = level.muted else { throw .unsupported("\(level.deviceName) can't mute") }
        try setInputMuted(!muted, uid: uid)
    }

    /// Makes a connected output the default output, as System Settings ▸ Sound ▸ Output. Rules that follow the default
    /// move with it.
    func setDefaultOutput(uid: String) throws(DefaultOutputError) {
        try devices.setDefaultOutput(uid: uid)
    }

    /// Makes a connected input the default input (what most apps record from), as System Settings ▸ Sound ▸ Input.
    func setDefaultInput(uid: String) throws(DefaultInputError) {
        try devices.setDefaultInput(uid: uid)
    }

    /// Hides an input from the input lists, or shows it again. Saved. Separate from hiding its output side.
    func setInputHidden(_ hidden: Bool, uid: String) throws {
        if hidden {
            try store.hideInput(HiddenDevice(deviceUID: uid, deviceName: devices.inputDevice(withUID: uid)?.systemName))
        } else {
            try store.unhideInput(deviceUID: uid)
        }
    }

    // MARK: Volume keys (phase 10)

    /// Runs the key tap exactly while an active audio device is set and Accessibility is granted, now and after every
    /// change of either. So nobody without an active device ever has the keys taken, or is asked for the permission.
    ///
    /// The tap keeps running while the active device is unplugged: `handleVolumeKey` then lets every key through.
    private func trackVolumeKeys() {
        guard isStarted else { return }
        let (wanted, trusted) = withObservationTracking {
            (store.activeAudioDevice != nil, accessibility.isTrusted)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackVolumeKeys() }
        }
        updateVolumeKeys(wanted: wanted, trusted: trusted)
    }

    /// Makes the volume keys control a connected device instead of the default output, saved. Only a connected device:
    /// a typo'd UID would otherwise sit there doing nothing. Once set, it stays set through unplugging (the keys go
    /// back to macOS until it returns). Applied at once, so a caller sees the device's volume and the keys' status.
    /// For the API and the menu bar panel.
    func setActiveAudioDevice(uid: String) throws(VolumeKeysChangeError) {
        guard let device = devices.device(withUID: uid) else { throw .deviceNotFound(uid) }
        do {
            try store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: device.uid, deviceName: device.systemName))
        } catch {
            throw .saveFailed(error.localizedDescription)
        }
        applyActiveAudioDeviceNow()
        // The moment the user asked for the keys: if they can't be taken yet, show the system dialog now.
        accessibility.requestIfNeeded()
        applyVolumeKeysNow()
    }

    /// The volume keys are macOS's again (they change the default output). Nothing set: nothing to do.
    func resetActiveAudioDevice() throws(VolumeKeysChangeError) {
        do {
            try store.setActiveAudioDevice(nil)
        } catch {
            throw .saveFailed(error.localizedDescription)
        }
        applyActiveAudioDeviceNow()
        applyVolumeKeysNow()  // the keys are macOS's again before the caller goes on
    }

    /// Hides a device from the device lists (the panel, Raycast's pickers, the widgets), or shows it again. Saved.
    /// Any UID can be hidden, connected or not (hiding is harmless: it only takes a device out of lists); a connected
    /// device's name is remembered so it can be shown again by name while unplugged. Hiding one that's hidden, or
    /// showing one that isn't, changes nothing. For the API and the menu bar panel.
    func setDeviceHidden(_ hidden: Bool, uid: String) throws {
        if hidden {
            try store.hide(HiddenDevice(deviceUID: uid, deviceName: devices.device(withUID: uid)?.systemName))
        } else {
            try store.unhide(deviceUID: uid)
        }
    }

    /// Picks the icon the panel shows for a device, or nil for its automatic one (from its transport). Saved in
    /// settings.json with the device's name, when it's connected, so the file says which device it is.
    func setDeviceIcon(_ icon: DeviceIcon?, uid: String) throws {
        try store.setIcon(icon, deviceUID: uid, deviceName: devices.anyDevice(withUID: uid)?.systemName)
    }

    /// Gives a device Arlowe Audio Router's own name, or nil (or blank) for macOS's name again. Saved in settings.json next
    /// to its icon, with macOS's name when it's connected.
    func setDeviceName(_ name: String?, uid: String) throws {
        try store.setName(name, deviceUID: uid, deviceName: devices.anyDevice(withUID: uid)?.systemName)
    }

    /// The name Arlowe Audio Router shows for a device, connected or not: the user's, else macOS's (connected), else
    /// `remembered` (what the caller knows, e.g. a volume reading), else the one settings.json remembers
    /// (`RulesStore.rememberedName`). nil if none is known: callers fall back to the UID.
    func deviceName(uid: String, remembered: String? = nil) -> String? {
        store.customName(forDeviceUID: uid) ?? devices.anyDevice(withUID: uid)?.name ?? remembered
            ?? store.rememberedName(forDeviceUID: uid)
    }

    /// A volume reading under the name Arlowe Audio Router shows (it comes from CoreAudio with macOS's): for the volume
    /// overlay and the API's System Volume.
    func named(_ volume: DeviceVolume) -> DeviceVolume {
        volume.named(deviceName(uid: volume.deviceUID, remembered: volume.deviceName) ?? volume.deviceName)
    }

    /// Starts or stops the tap right away, without waiting for the tracked update. For the API, like `reconcileNow`:
    /// a `PUT` should answer with the real `volumeKeys` status.
    func applyVolumeKeysNow() {
        guard isStarted else { return }
        updateVolumeKeys(wanted: store.activeAudioDevice != nil, trusted: accessibility.isTrusted)
    }

    private func updateVolumeKeys(wanted: Bool, trusted: Bool) {
        let status: VolumeKeysStatus
        if !wanted {
            keyTap.stop()
            status = .off
        } else if !trusted {
            keyTap.stop()
            status = .needsAccessibility
        } else {
            status = keyTap.start() ? .active : .tapFailed
        }
        if status != volumeKeys {
            Log.keys.info("Volume keys: \(status.rawValue, privacy: .public)")
            volumeKeys = status
        }
    }

    /// One volume key event from the tap. Returns true to take it from macOS: when the active device is connected
    /// and can do what the key asks. Anything else goes through, so the keys never just stop working (a device
    /// without a volume control, unplugged, or not set).
    ///
    /// Key up is taken exactly when the key down is (same check), and does nothing: macOS shouldn't see half a press.
    func handleVolumeKey(_ press: VolumeKeyPress) -> Bool {
        guard let active = store.activeAudioDevice,
              let current = activeDeviceVolume.current, current.deviceUID == active.deviceUID,
              press.key.change(for: current, fine: press.fine) != nil
        else { return false }
        guard press.isDown else { return true }
        do {
            if let change = try activeDeviceVolume.press(press.key, fine: press.fine) {
                // The level after the press: `current` is re-read by the set itself.
                if store.settings.showVolumeHUD, let now = activeDeviceVolume.current {
                    hud.show(named(now), at: store.settings.volumeHUDPosition)
                }
                Log.keys.debug("\(press.key, privacy: .public) → \(current.deviceName, privacy: .public): volume \(change.volume.map { String(format: "%.3f", $0) } ?? "–", privacy: .public), muted \(change.muted.map(String.init) ?? "–", privacy: .public)")
            }
        } catch {
            // Taken anyway: passing it on would change the *default* output, which is what the user asked us not to.
            Log.keys.error("\(press.key, privacy: .public) on \(current.deviceName, privacy: .public) failed: \(error.description, privacy: .public)")
        }
        return true
    }

    private func reconcileAndTrack() {
        guard isStarted else { return }
        // Reading `inputs` inside the tracking closure registers interest in exactly the properties it touched.
        let inputs = withObservationTracking {
            self.inputs
        } onChange: { [weak self] in
            // Called on the thread that's *about to* change a value (before the change lands), and only once.
            // Defer to a fresh main-actor task: by then the new values are in place.
            Task { @MainActor [weak self] in self?.reconcileAndTrack() }
        }
        reconcileCount += 1
        router.reconcile(inputs)
    }
}

/// Why the volume keys' device didn't change.
enum VolumeKeysChangeError: Error, Equatable, CustomStringConvertible {
    case deviceNotFound(String)
    case saveFailed(String)

    var description: String {
        switch self {
        case .deviceNotFound(let uid): "No connected output device with UID \(uid)"
        case .saveFailed(let message): "Couldn't save settings.json: \(message)"
        }
    }
}

/// The HTTP API's state, for the ⋯ menu and Arlowe's mood.
enum APIState: Equatable, Sendable, CustomStringConvertible {
    /// Before `startServer` finishes, and for good under tests (no server).
    case notStarted
    case listening(socket: String)
    case failed(String)

    var description: String {
        switch self {
        case .notStarted: "not started"
        case .listening(let socket): "listening on \(socket)"
        case .failed(let error): error
        }
    }
}

/// Whether Arlowe Audio Router has the volume keys. "off" unless an active audio device is set.
enum VolumeKeysStatus: String, Sendable {
    /// No active audio device: the keys are macOS's.
    case off
    /// The keys change the active audio device.
    case active
    /// An active device is set, but Accessibility isn't granted: the keys are still macOS's.
    case needsAccessibility = "needs-accessibility"
    /// Accessibility is granted but macOS refused the tap anyway: usually a stale grant from an older build. Remove
    /// Arlowe Audio Router from the Accessibility list and add it again.
    case tapFailed = "tap-failed"
}
