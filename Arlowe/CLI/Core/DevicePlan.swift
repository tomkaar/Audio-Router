import ArloweContracts

/// `devices volume | mute | unmute | default`: requests on a device itself.
enum DevicePlan {
    /// Volume and mute through `PUT /v1/devices/{uid}/volume`. Setting a volume also unmutes (decision 14.5a),
    /// which the app does if the device is muted.
    static func level(_ change: LevelPlan.Change, device: API.Device) -> Plan {
        let body: API.PutOutputVolume = switch change {
        case .mute: API.PutOutputVolume(muted: true)
        case .unmute: API.PutOutputVolume(muted: false)
        case .volume(let volume): API.PutOutputVolume(volume: volume, unmute: true)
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
