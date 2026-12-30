import Foundation

/// The connected devices as Arlowe Audio Router shows them: what the `DeviceMonitor` reports, under the names the user
/// gave them (`customName`, from settings.json; one name per UID, so both directions of the EarPods share it). Every
/// list, the API and Raycast read devices here, so none of them looks names up by itself.
///
/// Holds nothing itself: each read goes to the monitor and the settings, so whoever observes `devices` hears about a
/// plugged-in device and about a rename (observation tracks every observable property read while a getter runs).
@MainActor
struct AudioDevices {
    let monitor: any DeviceMonitor
    /// The user's name for a device UID, or nil for macOS's.
    let customName: @MainActor (String) -> String?

    /// The output devices with macOS's names.
    var systemDevices: [AudioDevice] { monitor.outputs }
    /// The input devices with macOS's names.
    var systemInputDevices: [AudioDevice] { monitor.inputs }
    var defaultOutputUID: String? { monitor.defaultOutputUID }
    var defaultInputUID: String? { monitor.defaultInputUID }
    var lastError: String? { monitor.lastError }

    /// The output devices under the names Arlowe Audio Router shows (the user's, else macOS's), sorted by those names.
    var devices: [AudioDevice] { named(systemDevices) }

    /// The input devices under the names Arlowe Audio Router shows, sorted by those names.
    var inputDevices: [AudioDevice] { named(systemInputDevices) }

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

    /// Makes a connected output the default output, as System Settings ▸ Sound ▸ Output does: where every app without a
    /// rule plays, and where rules that follow the default go. `defaultOutputUID` follows at once, and the Router
    /// moves those rules then.
    func setDefaultOutput(uid: String) throws(DefaultOutputError) {
        guard let device = systemDevices.first(where: { $0.uid == uid }) else { throw .notConnected(uid) }
        try monitor.setDefaultOutput(device)
    }

    /// Makes a connected input the default input, as System Settings ▸ Sound ▸ Input does: what most apps record
    /// from. `defaultInputUID` follows at once.
    func setDefaultInput(uid: String) throws(DefaultInputError) {
        guard let device = systemInputDevices.first(where: { $0.uid == uid }) else { throw .notConnected(uid) }
        try monitor.setDefaultInput(device)
    }

    private func named(_ list: [AudioDevice]) -> [AudioDevice] {
        list.map { $0.named(customName($0.uid)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
