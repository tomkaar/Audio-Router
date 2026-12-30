import Foundation

/// Output devices: one volume-and-mute watcher per connected device (what the API's device list and the panel's
/// sliders read), and the writes behind them. See AppModel's `deviceVolumes` for the stored dictionary.
extension AppModel {
    /// A connected device's own level, live. nil while its watcher is still resolving it (it would read another
    /// device's level, or nothing), or if it isn't connected.
    public func deviceLevel(uid: String) -> DeviceVolume? {
        deviceVolumes[uid]?.current.flatMap { $0.deviceUID == uid ? $0 : nil }
    }

    /// The default output's own level, live, under the name Arlowe Audio Router shows. nil if there's no default output.
    public var systemLevel: DeviceVolume? { systemVolume.current.map(named) }

    /// The active audio device's own level, live. nil if none is set or it isn't connected, and for the moment after a
    /// change while the volume control still follows the previous one.
    public var activeDeviceLevel: DeviceVolume? {
        activeDeviceVolume.current.flatMap { $0.deviceUID == store.activeAudioDevice?.deviceUID ? $0 : nil }
    }

    /// Changes a connected output's own volume, mute, or both. What's nil stays as it is.
    /// - Parameter unmute: setting a volume should be heard, so also unmute if it's muted. (`muted` wins if given.) A
    ///   device that can't mute never is, so this never fails on one, as `muted: false` would.
    public func changeDeviceLevel(uid: String, volume: Double? = nil, muted: Bool? = nil,
                           unmute: Bool = false) throws(DeviceVolumeError) {
        guard let watcher = deviceVolumes[uid] else { throw .noDevice("\(uid) isn't connected") }
        try Self.change(watcher, volume: volume, muted: muted, unmute: unmute)
    }

    /// The same for the default output, whichever device that is.
    public func changeSystemLevel(volume: Double? = nil, muted: Bool? = nil, unmute: Bool = false) throws(DeviceVolumeError) {
        try Self.change(systemVolume, volume: volume, muted: muted, unmute: unmute)
    }

    /// Volume first, then mute: if muting fails, the volume has changed.
    static func change(_ control: any DeviceVolumeControl, volume: Double?, muted: Bool?,
                       unmute: Bool) throws(DeviceVolumeError) {
        let wasMuted = control.current?.muted == true
        if let volume { try control.setVolume(volume) }
        if let muted {
            try control.setMuted(muted)
        } else if unmute, wasMuted {
            try control.setMuted(false)
        }
    }

    /// The menu bar panel's device slider. Also unmutes a muted device, as macOS's own slider does: dragging and still
    /// hearing nothing would look broken.
    public func setDeviceVolume(_ volume: Double, uid: String) throws(DeviceVolumeError) {
        guard deviceLevel(uid: uid) != nil else { throw .noDevice("\(uid) isn't connected") }
        try changeDeviceLevel(uid: uid, volume: min(max(volume, 0), 1), unmute: true)
    }

    /// The menu bar panel's mute button next to a device's slider.
    public func toggleDeviceMute(uid: String) throws(DeviceVolumeError) {
        guard let watcher = deviceVolumes[uid], let level = deviceLevel(uid: uid) else {
            throw .noDevice("\(uid) isn't connected")
        }
        guard let muted = level.muted else { throw .unsupported("\(level.deviceName) can't mute") }
        try watcher.setMuted(!muted)
    }

    /// Makes a connected output the default output, as System Settings ▸ Sound ▸ Output. Rules that follow the default
    /// move with it.
    public func setDefaultOutput(uid: String) throws(DefaultOutputError) {
        try devices.setDefaultOutput(uid: uid)
    }

    /// One device-volume watcher per connected output device, now and after every change of the device list: a new
    /// device gets one, an unplugged device's is dropped, the others are kept (so their listeners aren't rebuilt).
    func trackDeviceVolumes() {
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

    /// One watcher per UID: the ones still connected are kept (so their listeners aren't rebuilt), new devices get
    /// one, unplugged ones are dropped. nil if the set of devices didn't change (the watchers aren't Equatable; the
    /// set tells whether anything changed, and assigning only then saves an event).
    static func watchers(_ current: [String: any DeviceVolumeControl], for uids: [String],
                         make: (String) -> any DeviceVolumeControl) -> [String: any DeviceVolumeControl]? {
        var updated = current.filter { uids.contains($0.key) }
        for uid in uids where updated[uid] == nil {
            updated[uid] = make(uid)
        }
        return Set(updated.keys) == Set(current.keys) ? nil : updated
    }
}
