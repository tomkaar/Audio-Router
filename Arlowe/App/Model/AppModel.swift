import CoreAudio
import Foundation
import Observation

/// The whole app in one object: permission, monitors, rules and the Router, and the wiring that keeps routes in line
/// with them. The menu (and in phase 3 the socket API) read from here.
///
/// **Composition.** Devices, inputs, volume keys, and per-device settings each live in their own extension file
/// (AppModel+DeviceVolumes, +InputVolumes, +VolumeKeys, +DeviceSettings). Rules, browsers, system players and Arlowe's
/// mood too (+Rules, +Browsers, +SystemPlayers, +Mood). This file holds the stored properties, lifecycle (start/stop),
/// Router reconcile, and the HTTP server.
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
    var deviceVolumes: [String: any DeviceVolumeControl] = [:]
    @ObservationIgnored let makeDeviceVolume: @MainActor (DeviceVolumeTarget) -> any DeviceVolumeControl
    /// Every connected input device's own gain and mute, by UID (phase 12), like `deviceVolumes` for outputs. A device
    /// with a mic and a speaker has one watcher in each.
    var inputVolumes: [String: any DeviceVolumeControl] = [:]
    @ObservationIgnored let makeInputVolume: @MainActor (String) -> any DeviceVolumeControl
    /// Subscribers of `GET /v1/events`. Created lazily: its snapshot closure needs `self`.
    @ObservationIgnored private(set) lazy var stateEvents = StateEvents { [unowned self] in self.encodedStateForAPI() }
    /// Accessibility, which taking over the volume keys needs (phase 10).
    let accessibility: AccessibilityPermission
    /// Takes the volume keys while an active audio device is set; see `trackVolumeKeys`.
    @ObservationIgnored let keyTap: any VolumeKeyTapping
    /// Our volume overlay, shown on every key we take (macOS doesn't show its own for those).
    @ObservationIgnored let hud: any VolumeHUDPresenting
    /// Whether the volume keys are ours right now, or why not. For the menu and the API.
    var volumeKeys: VolumeKeysStatus = .off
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
    /// Whether a newer Arlowe Audio Router is on GitHub, for the panel's notice. Started by the app (not under tests).
    let updates: UpdateChecker
    /// The HTTP API on the Unix socket (routes in Server/APIRoutes.swift). nil when disabled (tests).
    @ObservationIgnored private(set) var server: SocketServer?
    /// Whether the API is up. A value, not text, so Arlowe's mood can tell starting from failed (see AppModel+Mood).
    private(set) var apiState: APIState = .notStarted
    /// One line for the menu: where the API listens, or why it doesn't.
    var apiStatus: String { apiState.description }

    @ObservationIgnored private var permissionPolling: Task<Void, Never>?
    @ObservationIgnored private(set) var isStarted = false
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
