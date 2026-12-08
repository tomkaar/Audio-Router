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
    @ObservationIgnored let systemVolume: any SystemVolumeControl
    /// Subscribers of `GET /v1/events`. Created lazily: its snapshot closure needs `self`.
    @ObservationIgnored private(set) lazy var stateEvents = StateEvents { [unowned self] in self.encodedStateForAPI() }
    /// The login item toggle. Not part of routing; here so the menu finds everything in one place.
    let launchAtLogin = LaunchAtLogin()
    /// The HTTP API on the Unix socket (routes in API/APIRoutes.swift). nil when disabled (tests).
    @ObservationIgnored private(set) var server: SocketServer?
    /// One line for the menu: where the API listens, or why it doesn't.
    private(set) var apiStatus = "not started"

    @ObservationIgnored private var permissionPolling: Task<Void, Never>?
    @ObservationIgnored private var isStarted = false
    /// How many reconciles have run. For tests and logs.
    @ObservationIgnored private(set) var reconcileCount = 0

    init(
        permission: AudioCapturePermission = AudioCapturePermission(),
        store: RulesStore = RulesStore(),
        backend: any AudioBackend = CoreAudioBackend(),
        systemVolume: any SystemVolumeControl = CoreAudioSystemVolume(),
        socketURL: URL? = SocketServer.defaultSocketURL
    ) {
        self.permission = permission
        self.systemVolume = systemVolume
        self.devices = DeviceMonitor()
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
        // Created last: its handler captures `self`, which Swift only allows once every stored property is set.
        // `weak`: the server must not keep the model alive (the model owns the server).
        self.server = socketURL.map { url in
            SocketServer(socketURL: url) { [weak self] request in
                self?.handleAPI(request) ?? .error(.internalServerError, code: "shutting_down", message: "AudioRouter is quitting")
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
        startServer()

        if let interval = permissionPollInterval {
            permissionPolling = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    self?.permission.refresh()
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
        stateEvents.finishAll()   // end open event streams cleanly before the server closes their connections
        server?.stop()
        router.stopAll()
        devices.stop()
        processes.stop()
    }

    /// Everything the Router decides from, read from the live objects.
    var inputs: RouterInputs {
        RouterInputs(
            permission: permission.status,
            rules: store.rules.values.sorted { $0.bundleID < $1.bundleID },
            deviceUIDs: Set(devices.devices.map(\.uid)),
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
                apiStatus = "listening on \(server.socketURL.lastPathComponent)"
            } catch {
                apiStatus = String(describing: error)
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
