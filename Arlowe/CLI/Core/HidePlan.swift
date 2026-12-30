/// `devices hide | show` (and `inputs hide | show`): a device in or out of the lists and pickers. Hiding never stops
/// anything: routing, the default and the volume keys keep working on a hidden device, which stays listed while
/// something uses it (the app's rule, as the panel does).
enum HidePlan {
    /// Nothing to send when it already is hidden. `inUse`: it will stay listed, so the message says why.
    static func hide(uid: String, name: String, isHidden: Bool, side: DeviceSide, inUse: Bool) -> Plan {
        guard !isHidden else { return Plan(request: nil, message: "\(name) already is hidden.") }
        let note = inUse ? " It stays listed while something uses it." : ""
        return Plan(request: .putHidden(side, uid: uid),
                    message: "\(name) is hidden.\(note)")
    }

    /// Nothing to send when it isn't hidden.
    static func show(_ device: ListedDevice, side: DeviceSide) -> Plan {
        guard device.isHidden else { return Plan(request: nil, message: "\(device.name) isn't hidden.") }
        return Plan(request: .deleteHidden(side, uid: device.uid),
                    message: "\(device.name) is shown again.")
    }
}
