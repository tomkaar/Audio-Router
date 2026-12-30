/// `devices volume | mute | unmute | default`: requests on a device itself.
enum DevicePlan {
    /// Volume and mute through `PUT /v1/devices/{uid}/volume`. Setting a volume also unmutes (decision 14.5a), but
    /// `muted: false` goes along only when the device *is* muted: a device that can't mute (often HDMI) would refuse it.
    static func level(_ change: LevelPlan.Change, device: API.Device) -> Plan {
        let body: API.PutVolume = switch change {
        case .mute: API.PutVolume(volume: nil, muted: true)
        case .unmute: API.PutVolume(volume: nil, muted: false)
        case .volume(let volume): API.PutVolume(volume: volume, muted: device.muted == true ? false : nil)
        }
        let unmuted = if case .volume = change, device.muted == true { " (unmuted)" } else { "" }
        return Plan(request: .putDeviceVolume(uid: device.uid, body),
                    message: "\(device.name) \(change.done)\(unmuted).")
    }

    /// `PUT /v1/default-output`; nothing when it already is the default.
    static func makeDefault(_ device: API.Device) -> Plan {
        guard !device.isDefault else { return Plan(request: nil, message: "\(device.name) already is the default output.") }
        return Plan(request: .putDefaultOutput(API.PutDefaultOutput(deviceUID: device.uid)),
                    message: "\(device.name) is now the default output.")
    }
}
