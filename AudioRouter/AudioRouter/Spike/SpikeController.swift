import Foundation
import Observation

/// TEMPORARY (steps 1.4–1.5, removed in step 1.6): drives the "Spike" menu so we can try bundle-ID taps on different apps
/// and devices without recompiling. One route at a time.
@MainActor
@Observable
final class SpikeController {
    struct Candidate: Identifiable {
        let name: String
        let bundleID: String
        var id: String { bundleID }
    }

    /// Apps for the step 1.5 experiments. Tapping an app that isn't running is itself an experiment (1.5c).
    static let candidates: [Candidate] = [
        Candidate(name: "Music", bundleID: "com.apple.Music"),
        Candidate(name: "Spotify", bundleID: "com.spotify.client"),
        Candidate(name: "Safari", bundleID: "com.apple.Safari"),
        Candidate(name: "WebKit WebContent (all WebKit apps!)", bundleID: "com.apple.WebKit.WebContent"),
        Candidate(name: "Chrome", bundleID: "com.google.Chrome"),
        Candidate(name: "Chrome Helper", bundleID: "com.google.Chrome.helper"),
    ]

    private(set) var session: RouteSession?
    private(set) var routeDescription = ""
    private(set) var statsLine = ""
    private(set) var lastError: String?
    private var timer: Timer?

    func start(_ candidate: Candidate, on device: AudioDevice) {
        stop()
        do {
            session = try RouteSession(bundleID: candidate.bundleID, outputUID: device.uid)
            routeDescription = "\(candidate.name) → \(device.name)"
            lastError = nil
            // Experiment 1.5e: log what the audio thread sees, from a timer (never from the audio thread itself).
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.logStats() }
            }
        } catch {
            lastError = String(describing: error)
            Log.routing.error("Spike failed: \(String(describing: error), privacy: .public)")
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        session?.stop()
        session = nil
        routeDescription = ""
        statsLine = ""
    }

    private func logStats() {
        guard let session else { return }
        statsLine = session.stats.snapshot().description
        Log.routing.info("Spike \(self.routeDescription, privacy: .public): \(self.statsLine, privacy: .public)")
    }
}
