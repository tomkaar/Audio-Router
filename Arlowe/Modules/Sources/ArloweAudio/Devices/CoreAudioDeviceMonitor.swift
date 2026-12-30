import ArloweCore
import CoreAudio
import Observation

/// The real `DeviceMonitor`, on the HAL. It updates by itself when devices are plugged in or removed, or when a default
/// changes in System Settings.
///
/// How: three `PropertyListener`s on the system object (step 1.1, inputs since 12.2):
///   - `kAudioHardwarePropertyDevices`: the device list changed (connect/disconnect)
///   - `kAudioHardwarePropertyDefaultOutputDevice`: the default output changed
///   - `kAudioHardwarePropertyDefaultInputDevice`: the default input changed (it fires twice per change; spike 12.1)
/// All trigger the same debounced refresh, which re-reads everything (listeners only say "something changed"). One
/// read of the device list gives both lists: a device with a mic and a speaker (EarPods) is in both, under one UID.
@MainActor
@Observable
public final class CoreAudioDeviceMonitor: DeviceMonitor {
    /// As CoreAudio lists them, sorted by name.
    public private(set) var outputs: [AudioDevice] = []
    /// As CoreAudio lists them, sorted by name.
    public private(set) var inputs: [AudioDevice] = []
    public private(set) var defaultOutputUID: String?
    public private(set) var defaultInputUID: String?
    /// Set when the device list couldn't be read or listening couldn't start.
    public private(set) var lastError: String?

    /// Makes a device the default input. The HAL in the app; tests record instead (they must never change the real
    /// default input).
    @ObservationIgnored private let writeDefaultInput: @MainActor (AudioDeviceID) throws -> Void
    /// Makes a device the default output; as `writeDefaultInput`, tests record instead.
    @ObservationIgnored private let writeDefaultOutput: @MainActor (AudioDeviceID) throws -> Void

    /// The one the app uses: defaults are set on the HAL.
    public convenience init() {
        self.init(writeDefaultInput: Self.writeDefaultInputToHAL, writeDefaultOutput: Self.writeDefaultOutputToHAL)
    }

    /// - Parameters:
    ///   - writeDefaultInput: what `setDefaultInput` does once the device is resolved; the HAL by default.
    ///   - writeDefaultOutput: the same for `setDefaultOutput`.
    init(
        writeDefaultInput: @escaping @MainActor (AudioDeviceID) throws -> Void = CoreAudioDeviceMonitor.writeDefaultInputToHAL,
        writeDefaultOutput: @escaping @MainActor (AudioDeviceID) throws -> Void = CoreAudioDeviceMonitor.writeDefaultOutputToHAL
    ) {
        self.writeDefaultInput = writeDefaultInput
        self.writeDefaultOutput = writeDefaultOutput
    }

    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private let debouncer = Debouncer(delay: .milliseconds(50))

    var isRunning: Bool { !listeners.isEmpty }

    /// Reads the current state and starts listening. Safe to call again (does nothing while running).
    public func start() {
        guard !isRunning else { return }
        refresh()
        do {
            let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                             kAudioHardwarePropertyDefaultInputDevice]
            listeners = try selectors.map { selector in
                // Delivered on the main queue, so we're already on the main actor; `assumeIsolated` tells Swift so
                // (and traps if that's ever not true). `weak` so a listener never keeps the monitor alive.
                try PropertyListener(objectID: .system, selector: selector, queue: .main) { [weak self] in
                    MainActor.assumeIsolated { self?.scheduleRefresh() }
                }
            }
            Log.devices.info("Device monitor started: \(self.outputs.count) output and \(self.inputs.count) input devices")
        } catch {
            listeners = []
            lastError = String(describing: error)
            Log.devices.error("Device monitor couldn't start listening: \(String(describing: error), privacy: .public)")
        }
    }

    public func stop() {
        listeners.forEach { $0.cancel() }
        listeners = []
        debouncer.cancel()
    }

    // MARK: - Default output

    /// `refresh()` makes `defaultOutputUID` follow at once; the listener confirms it a moment later.
    public func setDefaultOutput(_ device: AudioDevice) throws(DefaultOutputError) {
        // Resolved again from the UID: the ID in the list may be stale if the device was just replugged.
        guard let id = try? AudioObjectID.deviceID(forUID: device.uid) else { throw .notConnected(device.uid) }
        do {
            try writeDefaultOutput(id)
        } catch {
            throw .failed("Couldn't make \(device.systemName) the output: \(error)")
        }
        Log.devices.info("Default output set: \(device.uid, privacy: .public)")
        refresh()
    }

    /// The real `writeDefaultOutput`.
    static func writeDefaultOutputToHAL(_ id: AudioDeviceID) throws {
        try AudioObjectID.system.write(kAudioHardwarePropertyDefaultOutputDevice, value: id)
    }

    // MARK: - Default input

    /// `refresh()` makes `defaultInputUID` follow at once; the listener confirms it a moment later.
    public func setDefaultInput(_ device: AudioDevice) throws(DefaultInputError) {
        // Resolved again from the UID: the ID in the list may be stale if the device was just replugged.
        guard let id = try? AudioObjectID.deviceID(forUID: device.uid) else { throw .notConnected(device.uid) }
        do {
            try writeDefaultInput(id)
        } catch {
            throw .failed("Couldn't make \(device.systemName) the input: \(error)")
        }
        Log.devices.info("Default input set: \(device.uid, privacy: .public)")
        refresh()
    }

    /// The real `writeDefaultInput`.
    static func writeDefaultInputToHAL(_ id: AudioDeviceID) throws {
        try AudioObjectID.system.write(kAudioHardwarePropertyDefaultInputDevice, value: id)
    }

    // MARK: - Private

    private func scheduleRefresh() {
        debouncer.schedule { [weak self] in self?.refresh() }
    }

    /// Re-reads devices and both defaults. Only assigns when something changed, so SwiftUI (and the Router) don't
    /// react to no-op notifications.
    private func refresh() {
        do {
            let scan = try AudioDevice.currentDevices()
            let newDefaultOutput = try? AudioObjectID.readDefaultOutputDevice().readDeviceUID()
            let newDefaultInput = try? AudioObjectID.readDefaultInputDevice().readDeviceUID()

            logChanges(DeviceListDiff(old: outputs, new: scan.outputs), kind: "")
            logChanges(DeviceListDiff(old: inputs, new: scan.inputs), kind: "Input ")
            if newDefaultOutput != defaultOutputUID {
                Log.devices.info("Default output: \(newDefaultOutput ?? "none", privacy: .public)")
            }
            if newDefaultInput != defaultInputUID {
                Log.devices.info("Default input: \(newDefaultInput ?? "none", privacy: .public)")
            }

            if scan.outputs != outputs { outputs = scan.outputs }
            if scan.inputs != inputs { inputs = scan.inputs }
            if newDefaultOutput != defaultOutputUID { defaultOutputUID = newDefaultOutput }
            if newDefaultInput != defaultInputUID { defaultInputUID = newDefaultInput }
            lastError = nil
        } catch {
            lastError = String(describing: error)
            Log.devices.error("Device list unreadable: \(String(describing: error), privacy: .public)")
        }
    }

    private func logChanges(_ diff: DeviceListDiff, kind: String) {
        for device in diff.added {
            Log.devices.info("\(kind, privacy: .public)Connected: \(device.name, privacy: .public) [\(device.uid, privacy: .public)]")
        }
        for device in diff.removed {
            Log.devices.info("\(kind, privacy: .public)Disconnected: \(device.name, privacy: .public) [\(device.uid, privacy: .public)]")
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
