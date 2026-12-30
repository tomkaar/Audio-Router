import ArloweContracts

/// How levels and routes read, the same in every command.
enum LevelText {
    /// 0…1 as a whole percent: 0.455 → "46%".
    static func percent(_ volume: Double) -> String {
        "\(Int((volume * 100).rounded()))%"
    }

    /// A device's level: "45%", "muted", or `none` when it has no volume control.
    static func device(volume: Double?, muted: Bool?, style: Style) -> String {
        if muted == true { return "muted" }
        guard let volume else { return style.none }
        return percent(volume)
    }

    /// Where one destination plays and how loud: "AirPods Pro 80%", "default (MacBook Pro Speakers) muted",
    /// "EarPods 100% (device missing)".
    static func destination(_ destination: API.Destination) -> String {
        let name = destinationName(destination)
        let level = destination.muted ? "muted" : percent(destination.volume)
        let problem = problem(status: destination.status, error: destination.error).map { " (\($0))" } ?? ""
        return "\(name) \(level)\(problem)"
    }

    /// The device a destination plays on: its name, or "default (MacBook Pro Speakers)" when it follows the default.
    static func destinationName(_ destination: API.Destination) -> String {
        if destination.followsSystemDefault {
            return destination.deviceName.map { "default (\($0))" } ?? "default"
        }
        return destination.deviceName ?? destination.deviceUID ?? "unknown device"
    }

    /// A rule's destinations, main first.
    static func route(_ rule: API.Rule) -> String {
        rule.destinations.map(destination).joined(separator: ", ")
    }

    /// Statuses worth a word; nil for the normal ones (active, waiting for the app).
    static func problem(status: String, error: String?) -> String? {
        switch status {
        case "active", "waiting-for-app": nil
        case "device-missing": "device missing"
        case "same-device": "same device as another"
        case "no-permission": "no permission"
        case "pending": "starting"
        case "error": error.map { "error: \($0)" } ?? "error"
        default: status
        }
    }
}
