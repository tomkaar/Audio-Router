/// `apps route | unroute`: the request that changes where an app plays. Always one, or none when nothing would change.
enum RoutePlan {
    /// `route` replaces (decision Q10): afterwards the app plays only on `device`. `add` keeps the others.
    static func route(_ app: AppTarget, to device: DeviceTarget, add: Bool) -> Plan {
        let name = device.displayName
        let destinations = app.rule?.destinations ?? []
        if destinations.contains(where: device.isSame), add || destinations.count == 1 {
            return Plan(requests: [], message: "\(app.name) already plays on \(name).")
        }
        let request = PlannedRequest(action: .putAppOutput(bundleId: app.bundleId,
                                                           API.PutAppOutput(device: device.ref, add: add ? true : nil)),
                                     label: name)
        let plays = switch (destinations.isEmpty, add) {
        case (true, _): "now plays on"
        case (false, true): "now also plays on"
        case (false, false): "now plays only on"
        }
        return Plan(requests: [request], message: "\(app.name) \(plays) \(name).")
    }

    /// `unroute`: the whole rule, or one device (`--device`). Removing the last device removes the rule (the API
    /// does that).
    static func unroute(_ app: AppTarget, destination: API.Destination?) -> Plan {
        guard let rule = app.rule else { return Plan(requests: [], message: "\(app.name) isn't routed.") }
        let backToDefault = "\(app.name) plays on the system default again."
        guard let destination else {
            return Plan(requests: [PlannedRequest(action: .deleteRule(bundleId: app.bundleId), label: app.name)],
                        message: backToDefault)
        }
        let name = LevelText.destinationName(destination)
        let isLast = rule.destinations.count == 1
        return Plan(requests: [PlannedRequest(action: .deleteDestination(bundleId: app.bundleId, device: destination.ref),
                                              label: name)],
                    message: isLast ? backToDefault : "\(app.name) no longer plays on \(name).")
    }
}
