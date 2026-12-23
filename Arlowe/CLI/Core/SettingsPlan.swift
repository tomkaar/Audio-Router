/// `settings overlay | overlay-position`: the volume overlay's preferences, through `PUT /v1/settings` with only the
/// field that changes. Nothing to send when it already is so.
enum SettingsPlan {
    /// Added to every change: with the Raycast extension, its preferences win (it sends them at its next run).
    static let raycastNote = "With the Raycast extension, its own preferences replace this the next time it runs."

    static func overlay(_ value: OnOff, current: API.Settings) -> Plan {
        guard value.isOn != current.showVolumeHUD else {
            return Plan(requests: [], message: "The volume overlay already is \(value.rawValue).")
        }
        let body = API.PutSettings(showVolumeHUD: value.isOn, volumeHUDPosition: nil)
        return Plan(requests: [PlannedRequest(action: .putSettings(body), label: "the volume overlay")],
                    message: "The volume overlay is \(value.rawValue). \(raycastNote)")
    }

    static func position(_ position: OverlayPosition, current: API.Settings) -> Plan {
        guard position.api != current.volumeHUDPosition else {
            return Plan(requests: [], message: "The volume overlay already shows at the \(position.words).")
        }
        let off = current.showVolumeHUD ? "" : " It's off: `arlowe settings overlay on` shows it."
        let body = API.PutSettings(showVolumeHUD: nil, volumeHUDPosition: position.api)
        return Plan(requests: [PlannedRequest(action: .putSettings(body), label: "the overlay's position")],
                    message: "The volume overlay shows at the \(position.words).\(off) \(raycastNote)")
    }
}
