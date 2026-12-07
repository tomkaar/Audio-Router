@testable import AudioRouter

/// Test double for `AudioBackend`: records every route the Router starts and whether it was stopped, and can be told
/// to fail. No HAL calls, so Router tests run anywhere, fast, without muting real apps.
final class FakeBackend: AudioBackend {
    /// Return an error to make `startRoute` fail for that target/device (nil = succeed).
    var failure: (RouteSession.Target, String) -> RouteError? = { _, _ in nil }

    /// Every route ever started, in order (stopped ones included).
    private(set) var started: [FakeRoute] = []

    /// Routes started and not yet stopped.
    var running: [FakeRoute] { started.filter { !$0.isStopped } }

    func startRoute(target: RouteSession.Target, outputUID: String) throws(RouteError) -> any ActiveRoute {
        if let error = failure(target, outputUID) { throw error }
        let route = FakeRoute(target: target, outputUID: outputUID)
        started.append(route)
        return route
    }
}

final class FakeRoute: ActiveRoute {
    let target: RouteSession.Target
    let outputUID: String
    private(set) var isStopped = false
    private(set) var stopCount = 0

    init(target: RouteSession.Target, outputUID: String) {
        self.target = target
        self.outputUID = outputUID
    }

    func stop() {
        isStopped = true
        stopCount += 1
    }
}
