/// The seam between the Router's *decisions* and the HAL's *side effects*.
///
/// The Router (step 2.6) works out which routes should exist and calls `startRoute` / `stop()`. In the app that's
/// `CoreAudioBackend`, which creates real taps. In unit tests it's a `FakeBackend` that only records the calls. Real
/// taps in tests would mute real apps on the machine (and need the permission), so the Router's logic is tested
/// entirely against the fake.
protocol AudioBackend {
    /// Starts routing `target` to the output device with `outputUID`, at volume level `volume` (0…1).
    func startRoute(target: RouteSession.Target, outputUID: String, volume: Double) throws(RouteError) -> any ActiveRoute
}

extension AudioBackend {
    /// At full volume.
    func startRoute(target: RouteSession.Target, outputUID: String) throws(RouteError) -> any ActiveRoute {
        try startRoute(target: target, outputUID: outputUID, volume: 1)
    }
}

/// A route that is running. `stop()` tears it down; afterwards it's inert.
protocol ActiveRoute: AnyObject {
    var target: RouteSession.Target { get }
    var outputUID: String { get }
    /// Volume level 0…1. Changing it never restarts the route.
    var volume: Double { get }
    func setVolume(_ volume: Double)
    func stop()
}

extension RouteSession: ActiveRoute {}

/// The real backend: every route is a `RouteSession` (tap + aggregate + IOProc).
struct CoreAudioBackend: AudioBackend {
    func startRoute(target: RouteSession.Target, outputUID: String, volume: Double) throws(RouteError) -> any ActiveRoute {
        try RouteSession(target: target, outputUID: outputUID, volume: volume)
    }
}
