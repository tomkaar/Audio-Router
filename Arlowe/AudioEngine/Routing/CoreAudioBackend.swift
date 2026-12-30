import ArloweCore

extension RouteSession: ActiveRoute {}

/// The real backend: every route is a `RouteSession` (tap + aggregate + IOProc).
struct CoreAudioBackend: AudioBackend {
    func startRoute(target: RouteTarget, outputUID: String, volume: Double) throws(RouteError) -> any ActiveRoute {
        try RouteSession(target: target, outputUID: outputUID, volume: volume)
    }
}
