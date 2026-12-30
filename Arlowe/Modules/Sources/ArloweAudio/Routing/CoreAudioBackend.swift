import ArloweCore

extension RouteSession: ActiveRoute {}

/// The real backend: every route is a `RouteSession` (tap + aggregate + IOProc).
public struct CoreAudioBackend: AudioBackend {
    public init() {}

    public func startRoute(target: RouteTarget, outputUID: String, volume: Double) throws(RouteError) -> any ActiveRoute {
        try RouteSession(target: target, outputUID: outputUID, volume: volume)
    }

    /// Blocks until every route stopped so far is torn down. For quitting: the process exits right after, and a
    /// teardown still waiting would never run.
    public static func waitForPendingTeardowns() {
        RouteSession.waitForPendingTeardowns()
    }
}
