import Observation

/// Owns every running route and keeps them in line with the rules: the one place that starts and stops taps.
///
/// `reconcile(_:)` works like SwiftUI's diffing:
///   1. **Decide**: `RoutePlan(inputs)` works out the routes that *should* exist (pure).
///   2. **Compare**: any running route that's not in the plan, or differs from it (other device, other processes),
///      is stopped. Planned routes that aren't running are started.
///   3. **Volume**: running routes whose volume differs from their rule's get `setVolume`: a fade, not a restart.
///   4. **Publish**: one status per rule.
///
/// It doesn't matter *why* reconcile runs (device unplugged, Safari launched, rule edited, permission revoked): the
/// same inputs always produce the same routes. A route is never patched in place. A change means stop, then start.
/// A start that failed leaves no route behind, so the next reconcile simply tries again.
///
/// Bundle taps with process restore (spike 1.5b/c) simplify relaunch handling.
@MainActor
@Observable
final class Router {
    /// Status per rule, keyed by the rule's bundle ID.
    private(set) var statuses: [String: RuleStatus] = [:]
    /// The routes running right now (what was planned *and* started successfully).
    private(set) var running: [RouteKey: PlannedRoute] = [:]

    @ObservationIgnored private var sessions: [RouteKey: any ActiveRoute] = [:]
    @ObservationIgnored private let backend: any AudioBackend
    @ObservationIgnored private let learnHelpers: @MainActor (_ bundleID: String, _ helperIDs: [String]) -> Void

    /// - Parameter learnHelpers: called with owned helper IDs the rule doesn't know yet. The app passes
    ///   `RulesStore.addHelperBundleIDs`; saving changes the rules, which triggers the next reconcile.
    init(
        backend: any AudioBackend = CoreAudioBackend(),
        learnHelpers: @escaping @MainActor (_ bundleID: String, _ helperIDs: [String]) -> Void = { _, _ in }
    ) {
        self.backend = backend
        self.learnHelpers = learnHelpers
    }

    func reconcile(_ inputs: RouterInputs) {
        let plan = RoutePlan(inputs)

        for (bundleID, helperIDs) in plan.helpersToLearn.sorted(by: { $0.key < $1.key }) {
            Log.routing.info("Learned helpers for \(bundleID, privacy: .public): \(helperIDs.joined(separator: ", "), privacy: .public)")
            learnHelpers(bundleID, helperIDs)
        }

        // Stop first, so a route that moves to another device is torn down before its replacement starts.
        for (key, session) in sessions.sorted(by: { $0.key < $1.key }) {
            let current = PlannedRoute(target: session.target, outputUID: session.outputUID)
            guard plan.routes[key] != current else { continue }
            session.stop()
            sessions[key] = nil
            Log.routing.info("Stopped \(key.description, privacy: .public): \(current.target.description, privacy: .public) → \(current.outputUID, privacy: .public)")
        }

        var errors: [String: String] = [:]
        for (key, route) in plan.routes.sorted(by: { $0.key < $1.key }) where sessions[key] == nil {
            do {
                sessions[key] = try backend.startRoute(target: route.target, outputUID: route.outputUID,
                                                       volume: plan.volumes[key] ?? 1)
                Log.routing.info("Started \(key.description, privacy: .public): \(route.target.description, privacy: .public) → \(route.outputUID, privacy: .public)")
            } catch {
                // Keep the first error per rule; it's usually the cause of any others.
                if errors[key.bundleID] == nil { errors[key.bundleID] = error.description }
                Log.routing.error("Couldn't start \(key.description, privacy: .public): \(error.description, privacy: .public)")
            }
        }

        // Volume changes on routes that keep running (new routes already started at the right volume).
        for (key, session) in sessions.sorted(by: { $0.key < $1.key }) {
            guard let volume = plan.volumes[key], volume != session.volume else { continue }
            session.setVolume(volume)
            Log.routing.info("Volume \(key.description, privacy: .public): \(Int((volume * 100).rounded()))%")
        }

        let newStatuses = Dictionary(uniqueKeysWithValues: inputs.rules.map { rule in
            let status: RuleStatus = plan.blocked[rule.bundleID]
                ?? errors[rule.bundleID].map(RuleStatus.error)
                ?? (plan.appsRunning.contains(rule.bundleID) ? .active : .waitingForApp)
            return (rule.bundleID, status)
        })
        let newRunning = sessions.mapValues { PlannedRoute(target: $0.target, outputUID: $0.outputUID) }

        // Assign only on change, so observers (menu, later the API) don't react to no-op reconciles.
        if newStatuses != statuses { statuses = newStatuses }
        if newRunning != running { running = newRunning }
    }

    /// Stops every route, e.g. at quit. Statuses are left as they were.
    func stopAll() {
        for (key, session) in sessions {
            session.stop()
            Log.routing.info("Stopped \(key.description, privacy: .public)")
        }
        sessions = [:]
        running = [:]
    }
}
