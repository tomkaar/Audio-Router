import ArloweContracts

/// `arlowe devices list`: the output devices, default first.
///
/// ```
/// DEVICE                VOLUME  TYPE         ROLE         UID
/// MacBook Pro Speakers  45%     built-in     default      BuiltInSpeakerDevice
/// EarPods               30%     usb          volume keys  AppleUSBAudioEngine:Apple Inc.:EarPods:…
/// LG ULTRAGEAR          –       displayport  hidden       1E6DD35B-…
/// ```
enum DevicesListView {
    static func lines(_ devices: [API.Device], state: API.State, style: Style) -> [String] {
        guard !devices.isEmpty else { return ["No output devices."] }
        let table = Table(header: ["DEVICE", "VOLUME", "TYPE", "ROLE", "UID"], rows: devices.map { device in
            [
                Table.Cell(Terminal.escaped(device.name), .bold),
                Table.Cell(LevelText.device(volume: device.volume, muted: device.muted, style: style)),
                Table.Cell(Terminal.escaped(device.transport)),
                role(device, state: state, style: style),
                Table.Cell(Terminal.escaped(device.uid), .dim),
            ]
        })
        return table.render(style)
    }

    private static func role(_ device: API.Device, state: API.State, style: Style) -> Table.Cell {
        var roles: [String] = []
        if device.isDefault { roles.append("default") }
        if state.activeAudioDevice?.deviceUID == device.uid { roles.append("volume keys") }
        if device.isHidden { roles.append("hidden") }
        guard !roles.isEmpty else { return Table.Cell(style.none) }
        return Table.Cell(roles.joined(separator: style.separator), device.isDefault ? .green : .none)
    }

    /// `--json`: the API's own entries for the devices listed.
    struct JSON: Encodable {
        let devices: [API.Device]
    }
}
