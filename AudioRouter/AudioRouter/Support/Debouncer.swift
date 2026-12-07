import Foundation

/// Runs an action once, `delay` after the *last* call to `schedule`. Every new call restarts the wait.
///
/// Why: the HAL fires notifications in bursts. A Bluetooth device connecting sends 2–3 device-list changes within
/// about 20 ms. Re-reading the list once, after things settle, avoids flicker and wasted work.
@MainActor
final class Debouncer {
    private let delay: Duration
    private var pending: Task<Void, Never>?

    init(delay: Duration) {
        self.delay = delay
    }

    func schedule(_ action: @escaping @MainActor () -> Void) {
        pending?.cancel()
        pending = Task { [delay] in
            // A cancelled sleep throws; `try?` turns that into an early wake-up, and the check below catches it.
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            action()
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }
}
