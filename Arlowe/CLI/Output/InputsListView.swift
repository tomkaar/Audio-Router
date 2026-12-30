import ArloweContracts

/// `arlowe inputs list`: the inputs, default first.
///
/// ```
/// INPUT                   VOLUME  TYPE      ROLE     UID
/// MacBook Pro Microphone  60%     built-in  default  BuiltInMicrophoneDevice
/// EarPods                 muted   usb       –        AppleUSBAudioEngine:Apple, Inc.:EarPods:…
/// ```
enum InputsListView {
    static func lines(_ inputs: [API.Device], style: Style) -> [String] {
        guard !inputs.isEmpty else { return ["No input devices."] }
        let table = Table(header: ["INPUT", "VOLUME", "TYPE", "ROLE", "UID"], rows: inputs.map { input in
            [
                Table.Cell(Terminal.escaped(input.name), .bold),
                Table.Cell(LevelText.device(volume: input.volume, muted: input.muted, style: style)),
                Table.Cell(Terminal.escaped(input.transport)),
                role(input, style: style),
                Table.Cell(Terminal.escaped(input.uid), .dim),
            ]
        })
        return table.render(style)
    }

    private static func role(_ input: API.Device, style: Style) -> Table.Cell {
        let roles = (input.isDefault ? ["default"] : []) + (input.isHidden ? ["hidden"] : [])
        guard !roles.isEmpty else { return Table.Cell(style.none) }
        return Table.Cell(roles.joined(separator: style.separator), input.isDefault ? .green : .none)
    }

    /// `--json`: the API's own `inputDevices` entries for the inputs listed.
    struct JSON: Encodable {
        let inputDevices: [API.Device]
    }
}
