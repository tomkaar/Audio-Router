import AppKit
import ArloweAudio
import ArloweCore

/// Runs cleanup once when the app ends normally, and turns "please stop" signals into a normal end.
///
/// Three ways Arlowe Audio Router can be asked to stop, all ending in the same clean teardown:
///   - **Quit** in the menu → `NSApplication.terminate` → `willTerminateNotification`
///   - **SIGTERM** (`kill`, `killall Arlowe`, logout) and **SIGINT** (Ctrl-C in a terminal). By default these kill
///     the process on the spot. We ignore the default and listen with a `DispatchSource` instead: the handler then runs
///     as ordinary code on the main queue, *not* inside a signal handler, so it may call anything (HAL, logging,
///     AppKit). It just calls `terminate`, which leads to the path above.
///
/// What it can't cover: `kill -9` (SIGKILL can't be caught) and crashes. There the process dies with its routes
/// still running, and it's up to coreaudiod to drop our private taps and aggregates (step 2.7 check).
///
/// Why a teardown at all if the HAL cleans up after a dead process? Stopping the IOProc before the aggregate goes away
/// ends the audio cleanly instead of mid-cycle, and it's logged, so a normal quit is never "a crash we got away with".
@MainActor
final class Shutdown {
    private var actions: [@MainActor () -> Void] = []
    private var signalSources: [DispatchSourceSignal] = []
    private var observer: (any NSObjectProtocol)?
    private var hasRun = false

    /// - Parameter handleSignals: false under unit tests, so the test runner can stop the host its usual way.
    init(handleSignals: Bool) {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.run(reason: "quit") }
        }
        if handleSignals {
            signalSources = [SIGTERM, SIGINT].map(Self.terminateOnSignal)
        }
    }

    /// Adds a cleanup step. Steps run in the order they were added, once.
    func onTerminate(_ action: @escaping @MainActor () -> Void) {
        actions.append(action)
    }

    /// Runs the cleanup steps, then waits until every queued route teardown has finished: `willTerminate` is the last
    /// chance, the process exits as soon as it returns.
    func run(reason: String) {
        guard !hasRun else { return }
        hasRun = true
        Log.app.info("Shutting down (\(reason, privacy: .public))")
        actions.forEach { $0() }
        CoreAudioBackend.waitForPendingTeardowns()
        Log.app.info("Shutdown complete")
    }

    private static func terminateOnSignal(_ signal: Int32) -> DispatchSourceSignal {
        // Turn off the default action (exit immediately), then get told about the signal on the main queue.
        Darwin.signal(signal, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: signal, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                Log.app.info("Received signal \(signal), quitting")
                NSApplication.shared.terminate(nil)
            }
        }
        source.resume()
        return source
    }
}
