/// `apps route | unroute`: which requests change where an app plays.
enum RoutePlan {
    /// `route` replaces (decision Q10): afterwards the app plays only on `device`. `add` keeps the others.
    ///
    /// Gapless: the new device is set before anything is removed. If it already is a destination, the others are
    /// removed; else the main destination switches to it (`PUT` the rule) and then the extra ones go.
    static func route(_ app: AppTarget, to device: DeviceTarget, add: Bool) -> Plan {
        let name = device.displayName
        guard let rule = app.rule else {
            return Plan(requests: [PlannedRequest(bundleId: app.bundleId, action: .putRule(putRule(device, app: app)),
                                                  label: name)],
                        message: "\(app.name) now plays on \(name).")
        }

        let existing = rule.destinations.first(where: device.isSame)
        if add {
            guard existing == nil else { return Plan(requests: [], message: "\(app.name) already plays on \(name).") }
            let request = PlannedRequest(bundleId: app.bundleId,
                                         action: .putDestination(device: device.ref,
                                                                 API.PutDestination(volume: nil, muted: nil)),
                                         label: name)
            return Plan(requests: [request], message: "\(app.name) now also plays on \(name).")
        }

        let others: [API.Destination]
        var requests: [PlannedRequest] = []
        if existing != nil {
            others = rule.destinations.filter { !device.isSame(as: $0) }
            if others.isEmpty { return Plan(requests: [], message: "\(app.name) already plays on \(name).") }
        } else {
            requests.append(PlannedRequest(bundleId: app.bundleId, action: .putRule(putRule(device, app: app)),
                                           label: name))
            others = Array(rule.destinations.dropFirst())  // the main one was just replaced
        }
        requests += others.map(remove(from: app))
        return Plan(requests: requests, message: "\(app.name) now plays only on \(name).")
    }

    /// `unroute`: the whole rule, or one device (`--device`). Removing the last device removes the rule (the API
    /// does that).
    static func unroute(_ app: AppTarget, destination: API.Destination?) -> Plan {
        guard let rule = app.rule else { return Plan(requests: [], message: "\(app.name) isn't routed.") }
        let backToDefault = "\(app.name) plays on the system default again."
        guard let destination else {
            return Plan(requests: [PlannedRequest(bundleId: app.bundleId, action: .deleteRule, label: app.name)],
                        message: backToDefault)
        }
        let name = LevelText.destinationName(destination)
        let isLast = rule.destinations.count == 1
        return Plan(requests: [remove(from: app)(destination)],
                    message: isLast ? backToDefault : "\(app.name) no longer plays on \(name).")
    }

    private static func putRule(_ device: DeviceTarget, app: AppTarget) -> API.PutRule {
        switch device {
        case .device(let uid, _):
            API.PutRule(deviceUID: uid, followsSystemDefault: nil, appName: app.name, volume: nil, muted: nil)
        case .systemDefault:
            API.PutRule(deviceUID: nil, followsSystemDefault: true, appName: app.name, volume: nil, muted: nil)
        }
    }

    private static func remove(from app: AppTarget) -> (API.Destination) -> PlannedRequest {
        { destination in
            PlannedRequest(bundleId: app.bundleId,
                           action: .deleteDestination(device: destination.followsSystemDefault ? "default" : destination.deviceUID ?? ""),
                           label: LevelText.destinationName(destination))
        }
    }
}
