/// `keys set | reset`: which device the volume keys (F10/F11/F12) control.
enum KeysPlan {
    /// `PUT /v1/active-device`; `default` means hand them back (`reset`). Nothing to send when they already control
    /// that device.
    static func set(_ target: DeviceTarget, in state: API.State) -> Plan {
        switch target {
        case .systemDefault:
            return reset(in: state)
        case .device(let uid, let name):
            if state.activeAudioDevice?.deviceUID == uid {
                return Plan(requests: [], message: "The volume keys already control \(name).")
            }
            return Plan(requests: [PlannedRequest(action: .putActiveDevice(API.PutActiveAudioDevice(deviceUID: uid)),
                                                  label: name)],
                        message: "The volume keys now control \(name).")
        }
    }

    /// `DELETE /v1/active-device`; nothing to send when none is set.
    static func reset(in state: API.State) -> Plan {
        guard state.activeAudioDevice != nil else {
            return Plan(requests: [], message: "The volume keys already control the default output.")
        }
        return Plan(requests: [PlannedRequest(action: .deleteActiveDevice, label: "the volume keys")],
                    message: "The volume keys control the default output again.")
    }

    /// Why the keys don't control the device they're set to, or nil when they do. After `set` (the app may have just
    /// asked for Accessibility) and in `keys show`.
    static func problem(_ active: API.ActiveAudioDevice) -> String? {
        let name = active.deviceName ?? active.deviceUID
        if !active.isConnected {
            return "\(name) is unplugged: until it's back, the keys control the default output."
        }
        return switch active.volumeKeys {
        case "active": nil
        case "needs-accessibility":
            "Arlowe Audio Router needs Accessibility to take the keys: System Settings ▸ Privacy & Security ▸ Accessibility."
        case "tap-failed": "macOS refused the key tap, so the keys still control the default output."
        default: "The keys aren't taken (\(active.volumeKeys))."
        }
    }
}
