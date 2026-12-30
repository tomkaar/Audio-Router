import ArloweContracts

/// Which inputs `arlowe inputs list` shows, like the panel's Input Devices: the ones not hidden, plus a hidden one
/// that's the default input (the only way an input is "in use" for Arlowe); `all` shows every connected input. The
/// default first, then by name.
enum InputsSelection {
    static func inputs(in state: API.State, all: Bool) -> [API.Device] {
        state.inputDevices
            .filter { all || !$0.isHidden || $0.isDefault }
            .sorted { lhs, rhs in
                if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }
}
