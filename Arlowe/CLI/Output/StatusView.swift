import ArloweContracts

/// `arlowe status`: one screen of what the app is doing.
///
/// ```
/// Arlowe Audio Router 0.5.0 · permission granted
/// Output   MacBook Pro Speakers 45%
/// Input    MacBook Pro Microphone 80%
/// Keys     EarPods 30%
/// Routed   Spotify → AirPods Pro 80%, Desk Speakers 40% · ▶ playing
///          Music → default (MacBook Pro Speakers) muted · not running
/// ```
enum StatusView {
    static func lines(_ state: API.State, cliVersion: String, style: Style) -> [String] {
        var lines = [header(state, style: style)]

        if let system = state.systemVolume {
            let name = Terminal.escaped(system.deviceName)
            lines.append(row("Output", "\(name) \(LevelText.device(volume: system.volume, muted: system.muted, style: style))", style))
        } else {
            lines.append(row("Output", "no output device", style))
        }
        if let input = state.inputDevices.first(where: \.isDefault) {
            let name = Terminal.escaped(input.name)
            lines.append(row("Input", "\(name) \(LevelText.device(volume: input.volume, muted: input.muted, style: style))", style))
        }
        if let active = state.activeAudioDevice {
            let name = Terminal.escaped(active.deviceName ?? active.deviceUID)
            let detail = active.isConnected
                ? LevelText.device(volume: active.volume, muted: active.muted, style: style)
                : "unplugged"
            lines.append(row("Keys", "\(name) \(detail)", style))
        }

        let rows = AppsSelection.rows(in: state, all: false).filter { $0.rule != nil }
        if rows.isEmpty {
            lines.append(row("Routed", "no apps", style))
        }
        for (index, app) in rows.enumerated() {
            let label = index == 0 ? "Routed" : ""
            lines.append(row(label, routed(app, style: style), style))
        }

        if let note = versionNote(app: state.version, cli: cliVersion) {
            lines.append("")
            lines.append(style.paint(Terminal.escaped(note), .yellow))
        }
        return lines
    }

    /// Decision Q17: the tool and the app should be the same version; say so when they aren't.
    static func versionNote(app: String, cli: String) -> String? {
        guard cli != "unknown", app != cli else { return nil }
        return "Note: arlowe \(cli), app \(app). Restart Arlowe Audio Router to update it."
    }

    private static func header(_ state: API.State, style: Style) -> String {
        let title = style.paint("Arlowe Audio Router \(Terminal.escaped(state.version))", .bold)
        let permission = switch state.permission {
        case "granted": style.paint("permission granted", .green)
        case "denied": style.paint("permission denied: allow it in System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording", .red)
        default: style.paint("permission \(Terminal.escaped(state.permission))", .yellow)
        }
        return title + style.separator + permission
    }

    private static func routed(_ app: AppRow, style: Style) -> String {
        let name = Terminal.escaped(app.name)
        guard let rule = app.rule else { return name }
        let state = app.isPlaying ? style.paint(style.playing, .green)
            : app.isRunning ? "silent" : style.paint("not running", .dim)
        let route = Terminal.escaped(LevelText.route(rule))
        return "\(name) \(style.arrow) \(route)\(style.separator)\(state)"
    }

    /// A label in a fixed 9-character column, then the value.
    private static func row(_ label: String, _ value: String, _ style: Style) -> String {
        style.paint(label.padding(toLength: 9, withPad: " ", startingAt: 0), .dim) + value
    }
}
