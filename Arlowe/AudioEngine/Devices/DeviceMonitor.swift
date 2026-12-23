import CoreAudio
import Observation

/// The live lists of output and input devices, and the current default output and input. It updates by itself when
/// devices are plugged in or removed, or when a default changes in System Settings.
///
/// How: three `PropertyListener`s on the system object (step 1.1, inputs since 12.2):
///   - `kAudioHardwarePropertyDevices`: the device list changed (connect/disconnect)
///   - `kAudioHardwarePropertyDefaultOutputDevice`: the default output changed
///   - `kAudioHardwarePropertyDefaultInputDevice`: the default input changed (it fires twice per change; spike 12.1)
/// All trigger the same debounced refresh, which re-reads everything (listeners only say "something changed"). One
/// read of the device list gives both lists: a device with a mic and a speaker (EarPods) is in both, under one UID.
///
/// Names: `devices` and `inputDevices` carry the names the user gave devices (`customName`, from settings.json; one
/// name per UID, so both directions of the EarPods share it), so every list, the API and Raycast show them without
/// each having to look them up. `systemDevices` and `systemInputDevices` are what CoreAudio says.
@MainActor
@Observable
final class DeviceMonitor {
    /// The output devices as CoreAudio lists them, with macOS's names, sorted by them.
    private(set) var systemDevices: [AudioDevice] = []
    /// The input devices as CoreAudio lists them, with macOS's names, sorted by them.
    private(set) var systemInputDevices: [AudioDevice] = []
    private(set) var defaultOutputUID: String?
    private(set) var defaultInputUID: String?
    /// Set when the device list couldn't be read or listening couldn't start.
    private(set) var lastError: String?

    /// The user's name for a device UID, or nil for macOS's.
    @ObservationIgnored private let customName: @MainActor (String) -> String?
    /// Makes a device the default input. The HAL in the app; tests record instead (they must never change the real
    /// default input).
    @ObservationIgnored private let writeDefaultInput: @MainActor (AudioDeviceID) throws -> Void
    /// Makes a device the default output; as `writeDefaultInput`, tests record instead.
    @ObservationIgnored private let writeDefaultOutput: @MainActor (AudioDeviceID) throws -> Void

    /// - Parameters:
    ///   - customName: looked up each time `devices` is read. When it reads observable state (the `RulesStore`),
    ///     whoever observes `devices` also sees renames: observation tracks every observable property read while the
    ///     getter runs, the store's included.
    ///   - writeDefaultInput: what `setDefaultInput` does once the device is resolved; the HAL by default.
    ///   - writeDefaultOutput: the same for `setDefaultOutput`.
    init(customName: @escaping @MainActor (String) -> String? = { _ in nil },
         writeDefaultInput: @escaping @MainActor (AudioDeviceID) throws -> Void = DeviceMonitor.writeDefaultInputToHAL,
         writeDefaultOutput: @escaping @MainActor (AudioDeviceID) throws -> Void = DeviceMonitor.writeDefaultOutputToHAL) {
        self.customName = customName
        self.writeDefaultInput = writeDefaultInput
        self.writeDefaultOutput = writeDefaultOutput
    }

    /// The output devices under the names Arlowe Audio Router shows (the user's, else macOS's), sorted by those names.
    var devices: [AudioDevice] { named(systemDevices) }

    /// The input devices under the names Arlowe Audio Router shows, sorted by those names.
    var inputDevices: [AudioDevice] { named(systemInputDevices) }

    @ObservationIgnored private var listeners: [PropertyListener] = []
    @ObservationIgnored private let debouncer = Debouncer(delay: .milliseconds(50))

    var isRunning: Bool { !listeners.isEmpty }

    /// Reads the current state and starts listening. Safe to call again (does nothing while running).
    func start() {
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
            Log.devices.info("Device monitor started: \(self.systemDevices.count) output and \(self.systemInputDevices.count) input devices")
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

    /// Looks an output device up by its stable UID in the current list, under the name Arlowe Audio Router shows.
    func device(withUID uid: String) -> AudioDevice? {
        systemDevices.first { $0.uid == uid }.map { $0.named(customName(uid)) }
    }

    /// Looks an input device up by its stable UID in the current list, under the name Arlowe Audio Router shows.
    func inputDevice(withUID uid: String) -> AudioDevice? {
        systemInputDevices.first { $0.uid == uid }.map { $0.named(customName(uid)) }
    }

    /// A connected device in either direction: for what's kept per UID whatever the direction (names, icons).
    func anyDevice(withUID uid: String) -> AudioDevice? {
        device(withUID: uid) ?? inputDevice(withUID: uid)
    }

    // MARK: - Default output

    /// Makes a connected output the default output, as System Settings ▸ Sound ▸ Output does: where every app without a
    /// rule plays, and where rules that follow the default go. `defaultOutputUID` follows at once (the listener
    /// confirms it a moment later, and the Router moves those rules then).
    func setDefaultOutput(uid: String) throws(DefaultOutputError) {
        guard let device = systemDevices.first(where: { $0.uid == uid }) else { throw .notConnected(uid) }
        // Resolved again from the UID: the ID in the list may be stale if the device was just replugged.
        guard let id = try? AudioObjectID.deviceID(forUID: uid) else { throw .notConnected(uid) }
        do {
            try writeDefaultOutput(id)
        } catch {
            throw .failed("Couldn't make \(device.systemName) the output: \(error)")
        }
        Log.devices.info("Default output set: \(uid, privacy: .public)")
        refresh()
    }

    /// The real `writeDefaultOutput`.
    static func writeDefaultOutputToHAL(_ id: AudioDeviceID) throws {
        try AudioObjectID.system.write(kAudioHardwarePropertyDefaultOutputDevice, value: id)
    }

    // MARK: - Default input

    /// Makes a connected input the default input, as System Settings ▸ Sound ▸ Input does: what most apps record
    /// from. `defaultInputUID` follows at once (the listener confirms it a moment later).
    func setDefaultInput(uid: String) throws(DefaultInputError) {
        guard let device = systemInputDevices.first(where: { $0.uid == uid }) else { throw .notConnected(uid) }
        // Resolved again from the UID: the ID in the list may be stale if the device was just replugged.
        guard let id = try? AudioObjectID.deviceID(forUID: uid) else { throw .notConnected(uid) }
        do {
            try writeDefaultInput(id)
        } catch {
            throw .failed("Couldn't make \(device.systemName) the input: \(error)")
        }
        Log.devices.info("Default input set: \(uid, privacy: .public)")
        refresh()
    }

    /// The real `writeDefaultInput`.
    static func writeDefaultInputToHAL(_ id: AudioDeviceID) throws {
        try AudioObjectID.system.write(kAudioHardwarePropertyDefaultInputDevice, value: id)
    }

    // MARK: - Private

    private func named(_ list: [AudioDevice]) -> [AudioDevice] {
        list.map { $0.named(customName($0.uid)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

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

            logChanges(DeviceListDiff(old: systemDevices, new: scan.outputs), kind: "")
            logChanges(DeviceListDiff(old: systemInputDevices, new: scan.inputs), kind: "Input ")
            if newDefaultOutput != defaultOutputUID {
                Log.devices.info("Default output: \(newDefaultOutput ?? "none", privacy: .public)")
            }
            if newDefaultInput != defaultInputUID {
                Log.devices.info("Default input: \(newDefaultInput ?? "none", privacy: .public)")
            }

            if scan.outputs != systemDevices { systemDevices = scan.outputs }
            if scan.inputs != systemInputDevices { systemInputDevices = scan.inputs }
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

/// Why the default output couldn't be set.
enum DefaultOutputError: Error, Equatable, CustomStringConvertible {
    case notConnected(String)
    case failed(String)

    var description: String {
        switch self {
        case .notConnected(let uid): "No connected output device with UID \(uid)"
        case .failed(let message): message
        }
    }
}

/// Why the default input couldn't be set.
enum DefaultInputError: Error, Equatable, CustomStringConvertible {
    case notConnected(String)
    case failed(String)

    var description: String {
        switch self {
        case .notConnected(let uid): "No connected input device with UID \(uid)"
        case .failed(let message): message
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
