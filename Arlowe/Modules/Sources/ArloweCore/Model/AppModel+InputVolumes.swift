import Foundation

/// Input devices (phase 12): one gain-and-mute watcher per connected input, plus default-input and hidden-input
/// writes. Mirrors `AppModel+DeviceVolumes` for the output side.
extension AppModel {
    /// A connected input's own gain and mute, live. nil while its watcher is still resolving it, or if it isn't
    /// connected.
    public func inputLevel(uid: String) -> DeviceVolume? {
        inputVolumes[uid]?.current.flatMap { $0.deviceUID == uid ? $0 : nil }
    }

    /// Changes a connected input's gain, mute, or both. What's nil stays as it is: a new gain never unmutes (see
    /// `setInputVolume`), so unlike `changeDeviceLevel` there's no way to ask for it.
    public func changeInputLevel(uid: String, volume: Double? = nil, muted: Bool? = nil) throws(DeviceVolumeError) {
        guard let watcher = inputVolumes[uid] else { throw .noDevice("\(uid) isn't connected") }
        try Self.change(watcher, volume: volume, muted: muted, unmute: false)
    }

    /// Sets an input's gain. Unlike an output's slider this never unmutes: turning a muted mic up must not start
    /// sending your voice; unmuting is always its own, deliberate step.
    public func setInputVolume(_ volume: Double, uid: String) throws(DeviceVolumeError) {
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

    public func toggleInputMute(uid: String) throws(DeviceVolumeError) {
        guard let level = inputLevel(uid: uid) else { throw .noDevice("\(uid) isn't connected") }
        guard let muted = level.muted else { throw .unsupported("\(level.deviceName) can't mute") }
        try setInputMuted(!muted, uid: uid)
    }

    /// Makes a connected input the default input (what most apps record from), as System Settings ▸ Sound ▸ Input.
    public func setDefaultInput(uid: String) throws(DefaultInputError) {
        try devices.setDefaultInput(uid: uid)
    }

    /// Hides an input from the input lists, or shows it again. Saved. Separate from hiding its output side.
    public func setInputHidden(_ hidden: Bool, uid: String) throws {
        if hidden {
            try store.hideInput(HiddenDevice(deviceUID: uid, deviceName: devices.inputDevice(withUID: uid)?.systemName))
        } else {
            try store.unhideInput(deviceUID: uid)
        }
    }

    /// The same for inputs: one gain-and-mute watcher per connected input device.
    func trackInputVolumes() {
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
}
