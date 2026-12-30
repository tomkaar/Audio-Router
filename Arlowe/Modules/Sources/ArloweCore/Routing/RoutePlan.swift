/// Everything the Router decides from, as one plain value. Built from the live monitors (step 2.8) or made up in tests.
public struct RouterInputs: Equatable, Sendable {
    public var permission: AudioCapturePermissionStatus
    public var rules: [Rule]
    /// UIDs of the output devices connected right now.
    public var deviceUIDs: Set<String>
    /// The system default output right now: where `.systemDefault` rules go.
    public var defaultOutputUID: String?
    /// Apps with audio processes right now (ProcessMonitor).
    public var apps: [AudioApp]

    public init(permission: AudioCapturePermissionStatus, rules: [Rule], deviceUIDs: Set<String>,
                defaultOutputUID: String? = nil, apps: [AudioApp]) {
        self.permission = permission
        self.rules = rules
        self.deviceUIDs = deviceUIDs
        self.defaultOutputUID = defaultOutputUID
        self.apps = apps
    }
}

/// Names one route of one rule: which app, which of its destinations, which kind of tap. A destination has at most
/// one route of each kind.
public struct RouteKey: Hashable, Comparable, Sendable, CustomStringConvertible {
    public enum Kind: Comparable, Sendable {
        /// The app plus its owned helpers, by bundle ID. Exists even while the app isn't running (spike 1.5c).
        case bundle
        /// Shared-helper process objects attributed to the app (Safari's WebKit GPU process), by object ID.
        case sharedHelpers
    }

    public let bundleID: String
    /// Which of the rule's destinations (phase 11). The destination's *output*, not the device it resolves to right
    /// now: a destination that follows the default keeps its key when the default changes, and its route simply moves
    /// (stop, start), like any device change.
    public let output: Rule.Output
    public let kind: Kind

    /// Sorted by app, then destination, then kind, so logs and start order are stable.
    public static func < (lhs: RouteKey, rhs: RouteKey) -> Bool {
        (lhs.bundleID, lhs.output.description, lhs.kind) < (rhs.bundleID, rhs.output.description, rhs.kind)
    }

    public var description: String { "\(bundleID)/\(output)/\(kind)" }
}

/// What one route should look like: which processes, to which device. Two equal values = nothing to do.
public struct PlannedRoute: Hashable, Sendable {
    public let target: RouteTarget
    public let outputUID: String
}

/// How a rule is doing, for the menu and the API.
public enum RuleStatus: Hashable, Sendable, CustomStringConvertible {
    /// Routed, and the app has audio processes.
    case active
    /// The tap is in place and catches the app as soon as it launches.
    case waitingForApp
    /// The rule's device isn't connected (or, for a rule following the default, there's no usable default output);
    /// the app plays untapped until it's back.
    case deviceMissing
    /// System audio recording isn't granted, so nothing is tapped (a tap without it silences the app, spike 1.5g).
    case noPermission
    /// Only for a destination: it resolves to the same device as an earlier destination of the rule (one follows the
    /// default, the other names the device that's the default right now), which already plays the app there. Playing
    /// it twice would sound doubled. Never a rule's status.
    case sameDevice
    /// Starting a route failed. Retried on the next reconcile.
    case error(String)

    /// Stable code for the socket API (phase 3).
    public var code: String {
        switch self {
        case .active: "active"
        case .waitingForApp: "waiting-for-app"
        case .deviceMissing: "device-missing"
        case .noPermission: "no-permission"
        case .sameDevice: "same-device"
        case .error: "error"
        }
    }

    public var description: String {
        if case .error(let message) = self { return "error: \(message)" }
        return code
    }
}

/// The routes that *should* exist for some inputs, and why the others don't. A pure function of `RouterInputs`.
///
/// This is the "decide" half of the Router. Keeping it free of side effects means each rule of the hybrid design
/// (decision 16) is a plain unit test, and the "apply" half only has to compare two dictionaries.
struct RoutePlan: Equatable, Sendable {
    /// Every route that should be running.
    var routes: [RouteKey: PlannedRoute] = [:]
    /// The volume of each planned route: its destination's effective volume (0 while muted). Kept out of
    /// `PlannedRoute` on purpose: a different volume must not count as a different route, or every volume change (and
    /// every mute) would stop and restart the tap, an audible gap.
    var volumes: [RouteKey: Double] = [:]
    /// Destinations that get no route, and why (`noPermission`, `deviceMissing` or `sameDevice`), per rule.
    var blockedDestinations: [String: [Rule.Output: RuleStatus]] = [:]
    /// Rules that get no routes at all, and why (`noPermission` or `deviceMissing`).
    var blocked: [String: RuleStatus] = [:]
    /// Owned helper IDs seen in ProcessMonitor but not yet in the rule, per rule. The Router persists them.
    var helpersToLearn: [String: [String]] = [:]
    /// Rules whose app currently has audio processes.
    var appsRunning: Set<String> = []

    init(_ inputs: RouterInputs) {
        // Bundle IDs are case-insensitive; match rules to apps the same way.
        let appsByID = Dictionary(inputs.apps.map { ($0.bundleID.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })

        for rule in inputs.rules {
            let app = appsByID[rule.bundleID.lowercased()]
            if app != nil { appsRunning.insert(rule.bundleID) }

            // The rule as it will be once learned helpers are saved. Merging through `Rule` itself guarantees the
            // same sorting as the saved rule, so the reconcile after the save plans an *identical* tap: no
            // second rebuild.
            var merged = rule
            if let app, merged.addHelperBundleIDs(app.ownedHelperBundleIDs) {
                helpersToLearn[rule.bundleID] = merged.helperBundleIDs.filter { !rule.helperBundleIDs.contains($0) }
            }

            // Learning happens even when blocked: knowing Chrome's helpers is useful the moment routing resumes.
            guard inputs.permission == .granted else {
                blocked[rule.bundleID] = .noPermission
                blockedDestinations[rule.bundleID] = Dictionary(uniqueKeysWithValues: rule.destinations.map { ($0.output, .noPermission) })
                continue
            }

            // One independent route per destination (spike 11.1): its own tap of the app, on its own device.
            var usedDevices: Set<String> = []
            for destination in rule.destinations {
                // Resolving the default here is all "follow the default" takes: when the default changes, the planned
                // route's outputUID changes, and the Router handles that like any device change (stop, start).
                guard let outputUID = destination.output.resolvedUID(defaultOutputUID: inputs.defaultOutputUID),
                      inputs.deviceUIDs.contains(outputUID) else {
                    blockedDestinations[rule.bundleID, default: [:]][destination.output] = .deviceMissing
                    continue
                }
                // Two destinations on one device (the default, and that same device by name): the first plays it.
                guard usedDevices.insert(outputUID).inserted else {
                    blockedDestinations[rule.bundleID, default: [:]][destination.output] = .sameDevice
                    continue
                }

                let bundleKey = RouteKey(bundleID: rule.bundleID, output: destination.output, kind: .bundle)
                routes[bundleKey] = PlannedRoute(target: .bundleIDs(merged.tapBundleIDs), outputUID: outputUID)
                volumes[bundleKey] = destination.effectiveVolume

                if let objects = app?.sharedHelperObjectIDs, !objects.isEmpty {
                    // Same volume as the bundle tap: to the user it's one app.
                    let helpersKey = RouteKey(bundleID: rule.bundleID, output: destination.output, kind: .sharedHelpers)
                    routes[helpersKey] = PlannedRoute(target: .processObjects(objects), outputUID: outputUID)
                    volumes[helpersKey] = destination.effectiveVolume
                }
            }
            // While any destination plays, the app is tapped, and so silent on the default output (spike 11.1c): a
            // missing destination doesn't fall back. Only with none at all does the app play untapped.
            if usedDevices.isEmpty { blocked[rule.bundleID] = .deviceMissing }
        }
    }
}
