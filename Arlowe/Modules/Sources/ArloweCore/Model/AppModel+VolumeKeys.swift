import Foundation

/// Volume keys (phase 10): the CGEvent tap, the active audio device it controls, and the HUD it shows. The tap runs
/// only while an active device is set *and* Accessibility is granted; once set, the active device stays set through
/// unplugging (the keys fall back to macOS until it returns).
extension AppModel {
    /// Points `activeDeviceVolume` at the saved active audio device right away, without waiting for the
    /// observation-triggered update. For the API, like `reconcileNow`: a `PUT` should answer with the new device's
    /// volume. The tracked update still runs afterwards and finds nothing to change.
    func applyActiveAudioDeviceNow() {
        let target = store.activeAudioDevice.map { DeviceVolumeTarget.device(uid: $0.deviceUID) }
        if activeDeviceVolume.target != target { activeDeviceVolume.target = target }
    }

    /// Keeps `activeDeviceVolume` pointed at the saved active audio device, now and after every change of it. The
    /// same observation pattern as `reconcileAndTrack`, for one value.
    func trackActiveAudioDevice() {
        guard isStarted else { return }
        withObservationTracking {
            applyActiveAudioDeviceNow()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackActiveAudioDevice() }
        }
    }

    /// Makes the volume keys control a connected device instead of the default output, saved. Only a connected device:
    /// a typo'd UID would otherwise sit there doing nothing. Once set, it stays set through unplugging (the keys go
    /// back to macOS until it returns). Applied at once, so a caller sees the device's volume and the keys' status.
    /// For the API and the menu bar panel.
    public func setActiveAudioDevice(uid: String) throws(VolumeKeysChangeError) {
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
    public func resetActiveAudioDevice() throws(VolumeKeysChangeError) {
        do {
            try store.setActiveAudioDevice(nil)
        } catch {
            throw .saveFailed(error.localizedDescription)
        }
        applyActiveAudioDeviceNow()
        applyVolumeKeysNow()  // the keys are macOS's again before the caller goes on
    }

    /// Runs the key tap exactly while an active audio device is set and Accessibility is granted, now and after every
    /// change of either. So nobody without an active device ever has the keys taken, or is asked for the permission.
    ///
    /// The tap keeps running while the active device is unplugged: `handleVolumeKey` then lets every key through.
    func trackVolumeKeys() {
        guard isStarted else { return }
        let (wanted, trusted) = withObservationTracking {
            (store.activeAudioDevice != nil, accessibility.isTrusted)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackVolumeKeys() }
        }
        updateVolumeKeys(wanted: wanted, trusted: trusted)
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
}

/// Why the volume keys' device didn't change.
public enum VolumeKeysChangeError: Error, Equatable, CustomStringConvertible {
    case deviceNotFound(String)
    case saveFailed(String)

    public var description: String {
        switch self {
        case .deviceNotFound(let uid): "No connected output device with UID \(uid)"
        case .saveFailed(let message): "Couldn't save settings.json: \(message)"
        }
    }
}

/// Whether Arlowe Audio Router has the volume keys. "off" unless an active audio device is set.
public enum VolumeKeysStatus: String, Sendable {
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
