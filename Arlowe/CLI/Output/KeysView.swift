import ArloweContracts

/// `arlowe keys`: which device the volume keys control, and why not when they can't.
///
/// ```
/// The volume keys control EarPods (30%).
/// The volume keys control the default output (MacBook Pro Speakers), as macOS does.
/// ```
enum KeysView {
    static func lines(_ state: API.State, style: Style) -> [String] {
        guard let active = state.activeAudioDevice else {
            let current = state.devices.first(where: \.isDefault).map { " (\(Terminal.escaped($0.name)))" } ?? ""
            return ["The volume keys control the default output\(current), as macOS does."]
        }
        let name = style.paint(Terminal.escaped(active.deviceName ?? active.deviceUID), .bold)
        guard let problem = KeysPlan.problem(active) else {
            let level = LevelText.device(volume: active.volume, muted: active.muted, style: style)
            return ["The volume keys control \(name) (\(level))."]
        }
        return ["The volume keys are set to \(name).", style.paint(Terminal.escaped(problem), .yellow)]
    }

    /// `--json`: the API's `activeAudioDevice`, `null` when none is set (so a script can test for it).
    struct JSON: Encodable {
        let activeAudioDevice: API.ActiveAudioDevice?

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(activeAudioDevice, forKey: .activeAudioDevice)  // encode, not encodeIfPresent: null
        }

        private enum CodingKeys: String, CodingKey { case activeAudioDevice }
    }
}
