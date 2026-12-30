import ArloweContracts

/// `arlowe settings`: the app's preferences, one per line.
///
/// ```
/// Overlay   on
/// Position  top right
/// ```
enum SettingsView {
    static func lines(_ settings: API.Settings, style: Style) -> [String] {
        [
            row("Overlay", settings.showVolumeHUD ? "on" : "off", style),
            row("Position", OverlayPosition(settings.volumeHUDPosition).words, style),
        ]
    }

    private static func row(_ label: String, _ value: String, _ style: Style) -> String {
        style.paint(label.padding(toLength: 10, withPad: " ", startingAt: 0), .dim) + value
    }

    /// `--json`: the API's `settings`.
    struct JSON: Encodable {
        let settings: API.Settings
    }
}
