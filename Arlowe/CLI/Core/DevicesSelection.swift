import ArloweContracts

/// Which output devices `arlowe devices list` shows (decision 14.4b), like the panel's Output Devices: the ones not
/// hidden, plus a hidden one that's in use (the default output, the volume keys' device, or a rule's destination);
/// `all` shows every connected output. The default output first, then by name.
enum DevicesSelection {
    static func devices(in state: API.State, all: Bool) -> [API.Device] {
        let inUse = inUseUIDs(in: state)
        return state.devices
            .filter { all || !$0.isHidden || inUse.contains($0.uid) }
            .sorted { lhs, rhs in
                if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    /// Devices something uses: they stay listed even when hidden ("hidden from pickers, never from what uses it").
    static func inUseUIDs(in state: API.State) -> Set<String> {
        var uids = Set(state.devices.filter(\.isDefault).map(\.uid))
        if let active = state.activeAudioDevice { uids.insert(active.deviceUID) }
        for rule in state.rules {
            for destination in rule.destinations {
                if let uid = destination.deviceUID { uids.insert(uid) }
            }
        }
        return uids
    }
}
