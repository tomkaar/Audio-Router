import Foundation

/// Waits until `condition` holds, checking every 10 ms, for at most `timeout`. Returns whether it held.
///
/// For "something should happen" checks. A fixed sleep (`sleep 150 ms, then expect`) fails whenever the main actor is
/// busy for longer, e.g. with many suites running in parallel; polling with a generous timeout only waits as long as
/// needed. "Nothing should happen" checks keep a plain sleep: a busy main actor can only make fewer things happen.
@MainActor
func waitUntil(timeout: Duration = .defaultWaitUntil, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

extension Duration {
    /// The default timeout for `waitUntil`. 2 s on a dev Mac, 10 s under CI: GitHub's macOS runners are shared
    /// VMs with cold caches and many suites competing for the main actor, so 2 s flakes on perfectly good tests.
    static var defaultWaitUntil: Duration {
        ProcessInfo.processInfo.environment["CI"] != nil ? .seconds(10) : .seconds(2)
    }
}
