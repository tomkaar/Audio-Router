import CoreAudio
import Observation

/// The live list of output devices and the current default output. It updates by itself when devices are plugged in or
/// removed, or when the default changes in System Settings.
///
/// How: two `PropertyListener`s on the system object (step 1.1):
///   - `kAudioHardwarePropertyDevices`: the device list changed (connect/disconnect)
///   - `kAudioHardwarePropertyDefaultOutputDevice`: the default output changed
/// Both trigger the same debounced refresh, which re-reads everything (listeners only say "something changed").
@MainActor
@Observable
final class DeviceMonitor {
    private(set) var devices: [AudioDevice] = []
    private(set) var defaultOutputUID: String?
    /// Set when the device list couldn't be read or listening couldn't start.
    private(set) var lastError: String?

    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private let debouncer = Debouncer(delay: .milliseconds(50))

    var isRunning: Bool { !listeners.isEmpty }

    /// Reads the current state and starts listening. Safe to call again (does nothing while running).
    func start() {
        guard !isRunning else { return }
        refresh()
        do {
            listeners = try [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].map { selector in
                // Delivered on the main queue, so we're already on the main actor; `assumeIsolated` tells Swift so
                // (and traps if that's ever not true). `weak` so a listener never keeps the monitor alive.
                try PropertyListener(objectID: .system, selector: selector, queue: .main) { [weak self] in
                    MainActor.assumeIsolated { self?.scheduleRefresh() }
                }
            }
            Log.devices.info("Device monitor started: \(self.devices.count) output devices")
        } catch {
            listeners = []
            lastError = String(describing: error)
            Log.devices.error("Device monitor couldn't start listening: \(String(describing: error), privacy: .public)")
        }
    }

    func stop() {
        listeners.forEach { $0.cancel() }
        listeners = []
        debouncer.cancel()
    }

    /// Looks a device up by its stable UID in the current list.
    func device(withUID uid: String) -> AudioDevice? {
        devices.first { $0.uid == uid }
    }

    // MARK: - Private

    private func scheduleRefresh() {
        debouncer.schedule { [weak self] in self?.refresh() }
    }

    /// Re-reads devices and the default output. Only assigns when something changed, so SwiftUI (and later the
    /// Router) don't react to no-op notifications.
    private func refresh() {
        do {
            let newDevices = try AudioDevice.currentOutputDevices()
            let newDefault = try? AudioObjectID.readDefaultOutputDevice().readDeviceUID()

            let diff = DeviceListDiff(old: devices, new: newDevices)
            for device in diff.added {
                Log.devices.info("Connected: \(device.name, privacy: .public) [\(device.uid, privacy: .public)]")
            }
            for device in diff.removed {
                Log.devices.info("Disconnected: \(device.name, privacy: .public) [\(device.uid, privacy: .public)]")
            }
            if newDefault != defaultOutputUID {
                Log.devices.info("Default output: \(newDefault ?? "none", privacy: .public)")
            }

            if newDevices != devices { devices = newDevices }
            if newDefault != defaultOutputUID { defaultOutputUID = newDefault }
            lastError = nil
        } catch {
            lastError = String(describing: error)
            Log.devices.error("Device list unreadable: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Which devices appeared or disappeared between two snapshots, matched by UID. A pure value, for logging and tests;
/// the Router (step 2.6) will use the same idea for fallback/restore.
struct DeviceListDiff: Equatable {
    let added: [AudioDevice]
    let removed: [AudioDevice]

    init(old: [AudioDevice], new: [AudioDevice]) {
        let oldUIDs = Set(old.map(\.uid))
        let newUIDs = Set(new.map(\.uid))
        added = new.filter { !oldUIDs.contains($0.uid) }
        removed = old.filter { !newUIDs.contains($0.uid) }
    }

    var isEmpty: Bool { added.isEmpty && removed.isEmpty }
}
