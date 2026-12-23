import Foundation

/// `devices rename` (and `inputs rename`): Arlowe's own name for a device, shown everywhere (the panel, Raycast, the
/// volume overlay, these lists). One name per device: renaming the EarPods' output renames their mic too.
enum RenamePlan {
    /// The API's limit; the command refuses longer names before asking (exit 64).
    static let maxLength = 100

    /// A blank name, or macOS's own, means macOS's name again: the same as `reset` (as the API treats them).
    static func rename(_ device: API.Device, to newName: String) -> Plan {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name == device.systemName { return reset(device) }
        guard name != device.name else { return Plan(requests: [], message: "\(device.name) already is called that.") }
        return Plan(requests: [PlannedRequest(action: .putDeviceName(uid: device.uid, API.PutDeviceName(name: name)),
                                              label: device.name)],
                    message: "\(device.name) is now called \(name).")
    }

    /// `--reset`: nothing to send when it has macOS's name already.
    static func reset(_ device: API.Device) -> Plan {
        guard device.name != device.systemName else {
            return Plan(requests: [], message: "\(device.name) already has macOS's name.")
        }
        return Plan(requests: [PlannedRequest(action: .deleteDeviceName(uid: device.uid), label: device.name)],
                    message: "\(device.name) is called \(device.systemName) again (macOS's name).")
    }
}
