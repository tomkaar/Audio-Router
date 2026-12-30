/// `apps mute | unmute | volume`: the request that changes an app's level. Always one: the app itself applies it to every
/// device it's for, unmutes when a volume is set (decision 14.5a), and gives an app without a rule one that follows the
/// system default (`createRule`; decision Q8, as Raycast does), so it keeps playing where it was.
///
/// - `mute`/`unmute`: every device the app plays on, or the one given with `--device`.
/// - `volume`: refuses an app on several devices, unless told which (`--device`) or all (`--all`) (decision Q9): a split
///   like 80/40 was chosen on purpose. The app refuses it too; asked here first, the answer can name the devices.
enum LevelPlan {
    enum Change: Equatable {
        case mute
        case unmute
        /// 0…1.
        case volume(Double)
    }

    static func plan(_ change: Change, app: AppTarget, destination: API.Destination?, all: Bool = false) throws -> Plan {
        if case .volume = change, let rule = app.rule, rule.destinations.count > 1, destination == nil, !all {
            let levels = rule.destinations.map(LevelText.destination)
            throw CLIError.ambiguous("\(app.name) plays on \(rule.destinations.count) devices (\(Words.list(levels))). Pick one with --device, or use --all.")
        }

        let action: PlannedRequest.Action = switch (change, destination) {
        case (.volume(let volume), _):
            .putAppVolume(bundleId: app.bundleId,
                          API.PutAppVolume(volume: volume, device: destination?.ref, allDevices: all ? true : nil,
                                           createRule: true))
        case (_, let destination?):
            .putDestination(bundleId: app.bundleId, device: destination.ref,
                            API.PutDestination(volume: nil, muted: change == .mute))
        case (_, nil):
            .putAppMute(bundleId: app.bundleId, API.PutAppMute(muted: change == .mute, createRule: true))
        }
        return Plan(requests: [PlannedRequest(action: action, label: app.name)],
                    message: message(change, app: app, destination: destination))
    }

    private static func message(_ change: Change, app: AppTarget, destination: API.Destination?) -> String {
        guard let rule = app.rule else {
            return "\(app.name) \(change.done) (now routed: follows the system default)."
        }
        let targets = destination.map { [$0] } ?? rule.destinations
        let unmuted = if case .volume = change, targets.contains(where: \.muted) { " (unmuted)" } else { "" }
        let names = Words.list(targets.map(LevelText.destinationName))
        return "\(app.name) \(change.done) on \(names)\(unmuted)."
    }
}

extension LevelPlan.Change {
    /// "muted", "unmuted", "set to 50%".
    var done: String {
        switch self {
        case .mute: "muted"
        case .unmute: "unmuted"
        case .volume(let volume): "set to \(LevelText.percent(volume))"
        }
    }
}
