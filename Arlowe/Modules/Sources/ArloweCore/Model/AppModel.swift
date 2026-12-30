import Foundation
import Observation

/// What every way into the app shares, in one object: permission, monitors, rules and the Router, and the wiring that
/// keeps routes in line with them. The panel (Panel/) and the socket API (Server/) read and change it; it knows about
/// neither. They read its parts, and change things only through its actions: whatever changes something in the store, the
/// Router or the devices is internal to this module. What only the panel needs (players, updates, the login item) is in `PanelModel`.
///
/// **Composition.** Devices, inputs, volume keys, and per-device settings each live in their own extension file
/// (AppModel+DeviceVolumes, +InputVolumes, +VolumeKeys, +DeviceSettings). Rules and preferences too (+Rules, +Settings).
/// This file holds the stored properties, lifecycle (start/stop) and Router reconcile.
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
public final class AppModel {
    /// System Audio Recording, which routing needs.
    public let permission: any AudioCapturePermissionChecking
    /// The connected devices, under the names the user gave them.
    public let devices: AudioDevices
    public let processes: any ProcessMonitor
    public let store: RulesStore
    public let router: Router
    /// The default output's own volume and mute (the macOS slider). Not part of routing. Read from outside
    /// as `systemLevel`, changed with `changeSystemLevel`.
    @ObservationIgnored let systemVolume: any DeviceVolumeControl
    /// The active audio device's own volume and mute (phase 10): what the volume keys change while one is set.
    /// Its target follows `store.activeAudioDevice` (see `trackActiveAudioDevice`). Read from
    /// outside as `activeDeviceLevel`.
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
    /// Accessibility, which taking over the volume keys needs (phase 10).
    public let accessibility: any AccessibilityPermissionChecking
    /// Takes the volume keys while an active audio device is set; see `trackVolumeKeys`.
    @ObservationIgnored let keyTap: any VolumeKeyTapping
    /// Our volume overlay, shown on every key we take (macOS doesn't show its own for those).
    @ObservationIgnored let hud: any VolumeHUDPresenting
    /// Whether the volume keys are ours right now, or why not. For the menu and the API.
    public internal(set) var volumeKeys: VolumeKeysStatus = .off

    @ObservationIgnored private var permissionPolling: Task<Void, Never>?
    @ObservationIgnored private(set) var isStarted = false
    /// How many reconciles have run. For tests and logs.
    @ObservationIgnored private(set) var reconcileCount = 0

    /// Everything from outside comes in here, as a protocol: the app passes the real Mac (AppModel+Live), tests pass fakes. No
    /// defaults, so a test that forgets one doesn't compile instead of using the real thing.
    public init(
        permission: any AudioCapturePermissionChecking,
        store: RulesStore,
        devices: any DeviceMonitor,
        processes: any ProcessMonitor,
        backend: any AudioBackend,
        systemVolume: any DeviceVolumeControl,
        activeDeviceVolume: any DeviceVolumeControl,
        accessibility: any AccessibilityPermissionChecking,
        keyTap: any VolumeKeyTapping,
        hud: any VolumeHUDPresenting,
        deviceVolume: @escaping @MainActor (DeviceVolumeTarget) -> any DeviceVolumeControl,
        inputVolume: @escaping @MainActor (String) -> any DeviceVolumeControl
    ) {
        self.hud = hud
        self.makeDeviceVolume = deviceVolume
        self.makeInputVolume = inputVolume
        self.permission = permission
        self.accessibility = accessibility
        self.keyTap = keyTap
        self.systemVolume = systemVolume
        self.activeDeviceVolume = activeDeviceVolume
        // Read from the store each time, so observers of `devices` see renames too.
        self.devices = AudioDevices(monitor: devices) { [store] uid in store.customName(forDeviceUID: uid) }
        self.processes = processes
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
        // Last: its handler captures `self`, which Swift only allows once every stored property is set.
        keyTap.handler = { [weak self] press in self?.handleVolumeKey(press) ?? false }
    }

    /// The startup sequence (rules were loaded by `RulesStore.init`; the orphan sweep ran before this, see the app).
    /// - Parameters:
    ///   - requestPermission: show the system prompt if never asked. Off under tests.
    ///   - permissionPollInterval: how often to re-read the permission; nil turns polling off (tests).
    public func start(requestPermission: Bool = true, permissionPollInterval: Duration? = .seconds(5)) {
        guard !isStarted else { return }
        isStarted = true

        if requestPermission { permission.requestIfNeeded() }
        devices.monitor.start()
        processes.start()
        Log.app.info("Starting with \(self.store.rules.count) rule(s), permission \(self.permission.status.rawValue, privacy: .public)")
        reconcileAndTrack()
        trackActiveAudioDevice()
        trackVolumeKeys()
        trackDeviceVolumes()
        trackInputVolumes()
        trackRuledDeviceNames()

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
    public func stop() {
        guard isStarted else { return }
        isStarted = false
        permissionPolling?.cancel()
        permissionPolling = nil
        keyTap.stop()             // first: the keys must never stay taken by a quitting app
        router.stopAll()
        deviceVolumes = [:]  // dropping the watchers removes their listeners
        inputVolumes = [:]
        devices.monitor.stop()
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
