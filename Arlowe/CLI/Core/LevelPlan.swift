/// `apps mute | unmute | volume`: which requests change an app's level.
///
/// - `mute`/`unmute` without a device: one request, the app mutes it everywhere (`PUT …/mute`).
/// - No rule yet: one is created that follows the system default, with the change in it (decision Q8, as Raycast
///   does): the app keeps playing where it was, now through Arlowe Audio Router, which can then set its level.
/// - A rule: `volume` goes to its destinations, one request each, and refuses when there are several, unless told which
///   (`--device`) or all (`--all`) (decision Q9): a split like 80/40 was chosen on purpose.
/// - Setting a volume also unmutes (decision 14.5a, as Raycast, the panel and the volume keys do).
enum LevelPlan {
    enum Change: Equatable {
        case mute
        case unmute
        /// 0…1.
        case volume(Double)
    }

    static func plan(_ change: Change, app: AppTarget, destination: API.Destination?, all: Bool = false) throws -> Plan {
        // Muting everywhere is one thing the app does itself, also for an app without a rule.
        let muteEverywhere = change.volume == nil && destination == nil
            ? PlannedRequest(action: .putAppMute(bundleId: app.bundleId,
                                                 API.PutAppMute(muted: change.muted, createRule: true)),
                             label: app.name)
            : nil

        guard let rule = app.rule else {
            let request = muteEverywhere ?? PlannedRequest(
                action: .putRule(bundleId: app.bundleId,
                                 API.PutRule(deviceUID: nil, followsSystemDefault: true, appName: app.name,
                                             volume: change.volume, muted: change.muted)),
                label: "the system default"
            )
            return Plan(requests: [request],
                        message: "\(app.name) \(change.done) (now routed: follows the system default).")
        }

        let targets: [API.Destination]
        if let destination {
            targets = [destination]
        } else if case .volume = change, rule.destinations.count > 1, !all {
            let levels = rule.destinations.map(LevelText.destination)
            throw CLIError.ambiguous("\(app.name) plays on \(rule.destinations.count) devices (\(Words.list(levels))). Pick one with --device, or use --all.")
        } else {
            targets = rule.destinations
        }

        let requests = muteEverywhere.map { [$0] } ?? targets.map { target in
            PlannedRequest(action: .putDestination(bundleId: app.bundleId,
                                                   device: target.followsSystemDefault ? "default" : target.deviceUID ?? "",
                                                   API.PutDestination(volume: change.volume, muted: change.muted)),
                           label: LevelText.destinationName(target))
        }
        let unmuted = if case .volume = change, targets.contains(where: \.muted) { " (unmuted)" } else { "" }
        let names = Words.list(targets.map(LevelText.destinationName))
        return Plan(requests: requests, message: "\(app.name) \(change.done) on \(names)\(unmuted).")
    }
}

extension LevelPlan.Change {
    var volume: Double? {
        if case .volume(let volume) = self { volume } else { nil }
    }

    /// Volume always comes with `muted: false` (14.5a).
    var muted: Bool {
        switch self {
        case .mute: true
        case .unmute, .volume: false
        }
    }

    /// "muted", "unmuted", "set to 50%".
    var done: String {
        switch self {
        case .mute: "muted"
        case .unmute: "unmuted"
        case .volume(let volume): "set to \(LevelText.percent(volume))"
        }
    }
}
