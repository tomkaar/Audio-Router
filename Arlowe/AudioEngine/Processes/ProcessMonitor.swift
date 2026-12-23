import AppKit
import CoreAudio
import Observation

/// Which apps are audio clients right now, which of them are playing, and which helper processes belong to each.
///
/// Two consumers:
///   - **"Playing Now"** (menu now, Raycast in phase 4): `playingApps`.
///   - **The Router** (step 2.6): per app, `ownedHelperBundleIDs` to learn into the rule's bundle tap, and
///     `sharedHelperObjectIDs` for the object tap (Safari's WebKit GPU process).
///
/// How it stays current, all events funnelled into one debounced refresh (like `DeviceMonitor`):
///   - one listener on the system's `kAudioHardwarePropertyProcessObjectList`: a process connected to or left the HAL
///   - one listener **per process object** on `kAudioProcessPropertyIsRunning`: it started or stopped audio I/O.
///     These come and go with the processes, so each refresh syncs them with the current list.
///
/// Trap (found in step 2.5): we *read* `IsRunningOutput` (playing, not recording), but must *listen* on `IsRunning`.
/// A listener on `IsRunningOutput` registers without error and never fires (macOS 26). Only `IsRunning` notifies, and
/// output starting or stopping changes it too.
///
/// The monitor classifies helpers for the hybrid taps; grouping is a pure function in `AudioApp.group`, so the
/// interesting logic is unit-tested without CoreAudio.
@MainActor
@Observable
final class ProcessMonitor {
    /// Every app that has at least one audio process, sorted by name.
    private(set) var apps: [AudioApp] = []
    private(set) var lastError: String?

    var playingApps: [AudioApp] { apps.filter(\.isPlaying) }
    var isRunning: Bool { listObserver != nil }

    @ObservationIgnored private var listObserver: PropertyListener?
    @ObservationIgnored private var playingObservers: [AudioObjectID: PropertyListener] = [:]
    @ObservationIgnored private var identityCache: [AudioObjectID: ProcessIdentity] = [:]
    @ObservationIgnored private let debouncer = Debouncer(delay: .milliseconds(50))
    /// Never list Arlowe Audio Router itself: our IOProc makes us an output client while routing.
    @ObservationIgnored private let excludedBundleIDs: Set<String> = Set([Bundle.main.bundleIdentifier].compactMap(\.self))

    /// Reads the current state and starts listening. Safe to call again (does nothing while running).
    func start() {
        guard !isRunning else { return }
        do {
            listObserver = try PropertyListener(
                objectID: .system, selector: kAudioHardwarePropertyProcessObjectList, queue: .main
            ) { [weak self] in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            }
        } catch {
            lastError = String(describing: error)
            Log.processes.error("Process monitor couldn't start listening: \(String(describing: error), privacy: .public)")
            return
        }
        refresh()
        Log.processes.info("Process monitor started: \(self.apps.count) apps, \(self.playingApps.count) playing")
    }

    func stop() {
        listObserver?.cancel()
        listObserver = nil
        playingObservers.values.forEach { $0.cancel() }
        playingObservers = [:]
        debouncer.cancel()
    }

    /// The app with this bundle ID, if it currently has audio processes. Case-insensitive, like bundle IDs.
    func app(withBundleID bundleID: String) -> AudioApp? {
        apps.first { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    // MARK: - Private

    /// The parts of a process that never change while it runs, so they're looked up once per process object.
    private struct ProcessIdentity {
        let pid: pid_t
        let bundleID: String?
        let processName: String?
        let app: AppIdentity?
    }

    private func scheduleRefresh() {
        debouncer.schedule { [weak self] in self?.refresh() }
    }

    private func refresh() {
        let objectIDs: [AudioObjectID]
        do {
            objectIDs = try AudioObjectID.readProcessObjectList()
        } catch {
            lastError = String(describing: error)
            Log.processes.error("Process list unreadable: \(String(describing: error), privacy: .public)")
            return
        }

        // A process can quit between reading the list and reading its properties; it's simply skipped.
        let processes = objectIDs.compactMap(readProcess)
        syncPlayingObservers(with: Set(objectIDs))
        identityCache = identityCache.filter { objectIDs.contains($0.key) }

        let newApps = AudioApp.group(processes, excluding: excludedBundleIDs)
        logPlayingChanges(from: apps, to: newApps)
        if newApps != apps { apps = newApps }
        lastError = nil
    }

    private func readProcess(_ objectID: AudioObjectID) -> AudioProcess? {
        let identity: ProcessIdentity
        if let cached = identityCache[objectID] {
            identity = cached
        } else {
            guard let pid = try? objectID.readProcessPID() else { return nil }
            let bundleID = (try? objectID.readProcessBundleID()) ?? nil
            let processName = ProcessLookup.name(of: pid)
            identity = ProcessIdentity(
                pid: pid, bundleID: bundleID, processName: processName,
                app: Self.resolveApp(pid: pid, ownBundleID: bundleID, processName: processName)
            )
            // Only cache a complete answer: right after launch LaunchServices may not know the app yet, so an
            // unresolved process gets another try on the next refresh.
            if identity.app != nil { identityCache[objectID] = identity }
        }

        return AudioProcess(
            objectID: objectID,
            pid: identity.pid,
            bundleID: identity.bundleID,
            processName: identity.processName,
            isPlaying: (try? objectID.readProcessIsRunningOutput()) ?? false,
            app: identity.app
        )
    }

    /// Who a process belongs to: the app macOS holds *responsible* for it (Safari for its WebKit GPU process,
    /// Chrome for its helpers). If that isn't a launched app (a daemon), the process stands for itself.
    private static func resolveApp(pid: pid_t, ownBundleID: String?, processName: String?) -> AppIdentity? {
        let responsible = ProcessLookup.responsiblePID(for: pid)
        if let app = NSRunningApplication(processIdentifier: responsible), let bundleID = app.bundleIdentifier {
            return AppIdentity(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
        guard let ownBundleID else { return nil }
        return AppIdentity(bundleID: ownBundleID, name: processName ?? ownBundleID)
    }

    /// One `IsRunning` listener per live process object: add for new ones, drop for gone ones. (Not `IsRunningOutput`:
    /// that one never notifies; see the type comment.)
    private func syncPlayingObservers(with live: Set<AudioObjectID>) {
        for (objectID, observer) in playingObservers where !live.contains(objectID) {
            observer.cancel()
            playingObservers[objectID] = nil
        }
        for objectID in live where playingObservers[objectID] == nil {
            // If the process vanished meanwhile, adding fails; it'll be gone from the next list anyway.
            playingObservers[objectID] = try? PropertyListener(
                objectID: objectID, selector: kAudioProcessPropertyIsRunning, queue: .main
            ) { [weak self] in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            }
        }
    }

    private func logPlayingChanges(from old: [AudioApp], to new: [AudioApp]) {
        let wasPlaying = Set(old.filter(\.isPlaying).map(\.bundleID))
        for app in new where app.isPlaying && !wasPlaying.contains(app.bundleID) {
            let via = app.playingVia.isEmpty ? "" : " via \(app.playingVia.joined(separator: ", "))"
            Log.processes.info("Playing: \(app.name, privacy: .public) [\(app.bundleID, privacy: .public)]\(via, privacy: .public)")
        }
        let nowPlaying = Set(new.filter(\.isPlaying).map(\.bundleID))
        for bundleID in wasPlaying.subtracting(nowPlaying) {
            Log.processes.info("Stopped: \(bundleID, privacy: .public)")
        }
    }
}
