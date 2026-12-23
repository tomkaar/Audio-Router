/// `inputs volume | mute | unmute | default`: requests on an input itself.
enum InputPlan {
    /// Gain and mute through `PUT /v1/input-devices/{uid}/volume`. Unlike outputs, **setting the gain never unmutes**
    /// (as the API): unmuting a mic should be a decision of its own, never a side effect. The message says when it
    /// stays muted.
    static func level(_ change: LevelPlan.Change, input: API.Device) -> Plan {
        let body: API.PutVolume = switch change {
        case .mute: API.PutVolume(volume: nil, muted: true)
        case .unmute: API.PutVolume(volume: nil, muted: false)
        case .volume(let volume): API.PutVolume(volume: volume, muted: nil)
        }
        let stillMuted = if case .volume = change, input.muted == true { " (still muted)" } else { "" }
        return Plan(requests: [PlannedRequest(action: .putInputVolume(uid: input.uid, body), label: input.name)],
                    message: "\(input.name) \(change.done)\(stillMuted).")
    }

    /// `PUT /v1/default-input`; nothing when it already is the default.
    static func makeDefault(_ input: API.Device) -> Plan {
        guard !input.isDefault else { return Plan(requests: [], message: "\(input.name) already is the default input.") }
        return Plan(requests: [PlannedRequest(action: .putDefaultInput(API.PutDefaultInput(deviceUID: input.uid)),
                                              label: input.name)],
                    message: "\(input.name) is now the default input.")
    }
}
