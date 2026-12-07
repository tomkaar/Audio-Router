import CoreAudio
import Darwin
import Foundation
import Observation

/// TEMPORARY (steps 1.4–1.5, removed in step 1.6): drives the "Spike" menu so we can try bundle-ID taps on different apps
/// and devices without recompiling. One route at a time.
@MainActor
@Observable
final class SpikeController {
    struct Candidate: Identifiable {
        let name: String
        let bundleIDs: [String]
        var id: String { bundleIDs.joined(separator: "+") }

        init(_ name: String, _ bundleIDs: String...) {
            self.name = name
            self.bundleIDs = bundleIDs
        }
    }

    /// Apps for the step 1.5 experiments. Tapping an app that isn't running is itself an experiment (1.5c).
    static let candidates: [Candidate] = [
        Candidate("Music", "com.apple.Music"),
        Candidate("Spotify", "com.spotify.client"),
        Candidate("Safari", "com.apple.Safari"),
        Candidate("WebKit WebContent (all WebKit apps!)", "com.apple.WebKit.WebContent"),
        Candidate("WebKit GPU (all WebKit apps!)", "com.apple.WebKit.GPU"),
        Candidate("Chrome", "com.google.Chrome"),
        Candidate("Chrome Helper", "com.google.Chrome.helper"),
        Candidate("Chrome + Helper", "com.google.Chrome", "com.google.Chrome.helper"),
    ]

    private(set) var session: RouteSession?
    private(set) var routeDescription = ""
    private(set) var statsLine = ""
    private(set) var lastError: String?
    private var timer: Timer?

    func start(_ candidate: Candidate, on device: AudioDevice) {
        start(.bundleIDs(candidate.bundleIDs), named: candidate.name, on: device)
    }

    /// Experiment 1.5d: tap every process that is outputting audio right now (except us), by *process object ID*
    /// to compare with bundle-ID taps.
    func startPlayingProcesses(on device: AudioDevice) {
        let playing = Self.playingProcessObjects()
        guard !playing.isEmpty else {
            lastError = "No process is playing audio right now"
            return
        }
        Log.routing.info("Tapping playing process objects: \(playing.map(String.init).joined(separator: ", "), privacy: .public)")
        start(.processObjects(playing), named: "Playing processes \(playing)", on: device)
    }

    private func start(_ target: RouteSession.Target, named name: String, on device: AudioDevice) {
        stop()
        do {
            session = try RouteSession(target: target, outputUID: device.uid)
            routeDescription = "\(name) → \(device.name)"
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

    private static func playingProcessObjects() -> [AudioObjectID] {
        let objects: [AudioObjectID] = (try? AudioObjectID.system.readArray(kAudioHardwarePropertyProcessObjectList)) ?? []
        return objects.filter { object in
            let playing = (try? object.readBool(kAudioProcessPropertyIsRunningOutput)) ?? false
            let bundleID = try? object.readString(kAudioProcessPropertyBundleID)
            return playing && bundleID != Bundle.main.bundleIdentifier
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

    /// Experiment 1.5d: which *process* actually plays an app's audio? Logs every process object the HAL knows,
    /// those currently outputting audio first. "responsible" is the app macOS attributes the process to (helpers
    /// and XPC services → their host app).
    func logAudioProcesses() {
        do {
            let objects: [AudioObjectID] = try AudioObjectID.system.readArray(kAudioHardwarePropertyProcessObjectList)
            let rows = objects.map { object -> (playing: Bool, line: String) in
                let pid = (try? object.read(kAudioProcessPropertyPID, as: pid_t.self)) ?? -1
                let bundleID = (try? object.readString(kAudioProcessPropertyBundleID)) ?? "-"
                let playing = (try? object.readBool(kAudioProcessPropertyIsRunningOutput)) ?? false
                let responsible = SpikeProcessLookup.responsiblePID(for: pid)
                let owner = responsible == pid ? "itself" : "\(SpikeProcessLookup.name(of: responsible)) (\(responsible))"
                let line = "\(playing ? "▶ PLAYING" : "  idle   ") pid \(pid) \(SpikeProcessLookup.name(of: pid)) "
                    + "· bundle \(bundleID) · responsible: \(owner) · object \(object)"
                return (playing, line)
            }
            Log.routing.info("Audio processes (\(objects.count)):")
            for row in rows.sorted(by: { $0.playing && !$1.playing }) {
                Log.routing.info("\(row.line, privacy: .public)")
            }
        } catch {
            Log.routing.error("Process list unreadable: \(String(describing: error), privacy: .public)")
        }
    }

    private func logStats() {
        guard let session else { return }
        statsLine = session.stats.snapshot().description
        Log.routing.info("Spike \(self.routeDescription, privacy: .public): \(self.statsLine, privacy: .public)")
    }
}

/// TEMPORARY process lookups for the spike diagnostics. Step 2.5 (ProcessMonitor) gets a proper version.
enum SpikeProcessLookup {
    /// Short process name from the kernel (`proc_name`), e.g. "Google Chrome Helper". "?" if the process is gone.
    static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return "?" }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// The PID macOS holds "responsible" for `pid` (e.g. Safari for its WebKit GPU process). Uses the private
    /// `responsibility_get_pid_responsible_for_pid`, loaded with dlsym like the TCC functions. Returns `pid` itself
    /// if unavailable.
    static func responsiblePID(for pid: pid_t) -> pid_t {
        guard let lookup = responsibilityFunction else { return pid }
        let responsible = lookup(pid)
        return responsible > 0 ? responsible : pid
    }

    private typealias ResponsibilityFunction = @convention(c) (pid_t) -> pid_t
    private static let responsibilityFunction: ResponsibilityFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: ResponsibilityFunction.self)
    }()
}
