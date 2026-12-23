import CoreAudio
import Foundation

/// One tap routed to one output device. Owns three HAL resources, created in this order:
///
///   1. **Process tap**: captures audio. With `.mutedWhenTapped`, the tapped processes' normal output goes silent
///      while we read the tap, which is what *moves* the audio instead of duplicating it.
///   2. **Private aggregate device**: a virtual device made of the real output device plus the tap. The tap shows
///      up as an input stream, the real device as the output. "Private" = only visible to our process.
///   3. **IOProc**: our callback, run by the HAL on every audio cycle, copying tap input → device output.
///
/// Teardown is the reverse: stop the IOProc
/// before destroying the device it runs on, and destroy the aggregate before the tap it contains.
///
/// Two kinds of target (decided in step 1.6, see the spike notes (docs/spike-notes.md, in git history before 2026-12-23)): bundle IDs (the default, survives relaunches) and
/// process objects (for audio played by shared system helpers like Safari's WebKit GPU process). A rule may own one of
/// each; the Router (step 2.6) decides.
///
/// The session does **not** check the audio-capture permission: the Router must never create one without it, because a
/// tap without permission silences the app everywhere (spike 1.5g).
///
/// Not `@MainActor` on purpose: the IOProc closure is created in `start()`, and a closure created in a main-actor
/// context would inherit that isolation, and Swift 6 would trap when the audio thread calls it.
final class RouteSession {
    /// What to tap.
    enum Target: Hashable, Sendable, CustomStringConvertible {
        /// By bundle ID (macOS 26). With process restore, the tap follows the app across relaunches (spike 1.5b).
        /// Only matches processes whose *own* bundle ID is listed, so helpers need their own entries (1.5d).
        case bundleIDs([String])
        /// By HAL process object ID. Tied to those exact processes: gone when they quit.
        case processObjects([AudioObjectID])

        var description: String {
            switch self {
            case .bundleIDs(let ids): ids.joined(separator: "+")
            case .processObjects(let objects): "objects-" + objects.map(String.init).joined(separator: "+")
            }
        }
    }

    let target: Target
    let outputUID: String
    let stats = IOStats()
    /// The volume level last set (0…1). The audio fades to it within one buffer.
    private(set) var volume: Double
    private let volumeControl: VolumeControl

    private var resources = Resources()
    /// The HAL calls our IOProc block on this high-priority queue.
    private let ioQueue = DispatchQueue(label: "com.tommyk.Arlowe.io", qos: .userInteractive)

    /// Teardown happens here, off the main thread: `AudioDeviceStop`/`AudioDeviceDestroyIOProcID` wait for the
    /// current audio cycle to finish, and HAL calls are IPC round trips to coreaudiod. Serial, so teardowns never
    /// overlap and always run in the order they were requested.
    private static let teardownQueue = DispatchQueue(label: "com.tommyk.Arlowe.teardown", qos: .utility)

    /// Builds and starts the route. On failure, everything created so far is torn down before the error is rethrown.
    convenience init(bundleID: String, outputUID: String) throws(RouteError) {
        try self.init(target: .bundleIDs([bundleID]), outputUID: outputUID)
    }

    /// - Parameter volume: level 0…1 (see `VolumeControl`); the route starts at it, no fade-in.
    init(target: Target, outputUID: String, volume: Double = 1) throws(RouteError) {
        self.target = target
        self.outputUID = outputUID
        self.volume = volume
        self.volumeControl = VolumeControl(level: volume)
        do {
            try start()
        } catch {
            stop()
            throw error
        }
    }

    deinit {
        stop()
    }

    // MARK: - Start

    private func start() throws(RouteError) {
        // Resolve the output's *current* device ID from its stable UID, right before use.
        guard let outputID = (try? AudioObjectID.deviceID(forUID: outputUID)) ?? nil else {
            throw .outputDeviceNotFound(uid: outputUID)
        }
        let outputIsBluetooth = AudioDevice.Transport(rawValue: (try? outputID.readTransportType()) ?? 0).isBluetooth
        // Where stereo goes on this device. (0, 1) for ordinary stereo outputs; e.g. (2, 3) for an interface whose
        // user picked outputs 3–4 as "stereo" in Audio MIDI Setup.
        let stereo = outputID.readPreferredStereoChannels()

        // 1. Process tap.
        let tapDescription: CATapDescription
        switch target {
        case .bundleIDs(let bundleIDs):
            tapDescription = CATapDescription(stereoMixdownOfProcesses: [])  // no process object IDs…
            tapDescription.bundleIDs = bundleIDs                            // …bundle IDs instead (macOS 26)
            tapDescription.isProcessRestoreEnabled = true                   // follow the app across relaunches
        case .processObjects(let objects):
            tapDescription = CATapDescription(stereoMixdownOfProcesses: objects)
        }
        tapDescription.uuid = UUID()                                        // the aggregate refers to the tap by this
        tapDescription.name = "Arlowe Audio Router tap: \(target)"
        tapDescription.muteBehavior = .mutedWhenTapped                      // silence the original output while tapped
        tapDescription.isPrivate = true                                     // invisible to other processes

        var tapID = AudioObjectID.unknown
        try RouteError.check(.createTap, AudioHardwareCreateProcessTap(tapDescription, &tapID))
        resources.tapID = tapID

        // 2. Private aggregate device = output device + tap.
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: AudioDevice.ownAggregatePrefix + target.description,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,    // the device the aggregate is built around…
            kAudioAggregateDeviceClockDeviceKey: outputUID,      // …and whose clock it runs on
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,          // start the tap when the device starts
            kAudioAggregateDeviceSubDeviceListKey: [
                // The only sub-device is also the clock, so it needs no drift compensation.
                [kAudioSubDeviceUIDKey: outputUID, kAudioSubDeviceDriftCompensationKey: false],
            ],
            kAudioAggregateDeviceTapListKey: [
                // Drift compensation resamples the tap to match the output clock. Off for Bluetooth: there it causes
                // rhythmic crackle. The spike showed the
                // aggregate also converts the tap's sample rate (48 kHz tap → 44.1 kHz EarPods).
                [kAudioSubTapUIDKey: tapDescription.uuid.uuidString, kAudioSubTapDriftCompensationKey: !outputIsBluetooth],
            ],
        ]

        var aggregateID = AudioObjectID.unknown
        try RouteError.check(.createAggregate, AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID))
        resources.aggregateID = aggregateID

        // 3. A new aggregate takes a moment to come alive. Starting it too early fails.
        guard aggregateID.waitUntilAlive(timeout: 2) else {
            throw .failed(.waitForAggregate, status: kAudioHardwareNotRunningError)
        }

        // 4. IOProc. The block captures only Sendable constants and `stats` (lock-free): never `self`, never
        //    main-actor state. `@Sendable` guarantees the closure has no actor isolation of its own.
        let stats = self.stats
        let volumeControl = self.volumeControl
        let (left, right) = (stereo.left, stereo.right)
        var procID: AudioDeviceIOProcID?
        try RouteError.check(.createIOProc, AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) {
            @Sendable _, input, _, output, _ in
            AudioCopy.copyTapToOutput(input: input, output: output, leftChannel: left, rightChannel: right,
                                      gain: volumeControl.nextRamp(), stats: stats)
        })
        resources.ioProcID = procID

        // 5. Go.
        try RouteError.check(.startDevice, AudioDeviceStart(aggregateID, procID))

        Log.routing.info("""
            Routing \(self.target, privacy: .public) → \(self.outputUID, privacy: .public) \
            (tap \(tapID), aggregate \(aggregateID), stereo ch \(left)/\(right), bluetooth: \(outputIsBluetooth), \
            volume \(Int((self.volume * 100).rounded()))%)
            """)
    }

    // MARK: - Volume

    /// Changes the volume while playing: no new tap, no gap, just a fade to the new level over the next buffer.
    func setVolume(_ volume: Double) {
        self.volume = volume
        volumeControl.setLevel(volume)
    }

    // MARK: - Stop

    /// Tears down whatever exists, in reverse order, on a background queue. Returns immediately; safe to call more
    /// than once. The session is inert afterwards: create a new one to route again.
    func stop() {
        stop(completion: nil)
    }

    /// `stop()` with a callback, run on the teardown queue once everything is destroyed.
    /// (Two methods instead of a default argument: a defaulted parameter wouldn't satisfy `ActiveRoute.stop()`.)
    func stop(completion: (@Sendable () -> Void)?) {
        let toDestroy = resources
        resources = Resources()
        guard toDestroy.exists else {
            completion?()
            return
        }
        let label = target.description
        Self.teardownQueue.async {
            toDestroy.destroy(label: label)
            completion?()
        }
    }

    /// Like `stop()`, but blocks until teardown has finished.
    func stopAndWait() {
        stop()
        Self.waitForPendingTeardowns()
    }

    /// Blocks until every teardown queued so far (by any session) has finished. Used at quit: the process exits right
    /// after, and a teardown still waiting on the queue would never run. (The HAL drops our private objects when the
    /// process dies, but a clean stop ends the IOProc properly and is logged.)
    static func waitForPendingTeardowns() {
        teardownQueue.sync {}  // a serial queue: this runs after everything queued before it
    }
}

// MARK: - Resources

extension RouteSession {
    /// The three HAL handles, as a plain value so teardown can move them to another queue.
    ///
    /// `@unchecked Sendable`: `AudioDeviceIOProcID` is an imported C function-pointer type that Swift can't prove
    /// Sendable. It's an opaque handle the HAL owns; we only pass it back to the HAL.
    struct Resources: @unchecked Sendable {
        var tapID = AudioObjectID.unknown
        var aggregateID = AudioObjectID.unknown
        var ioProcID: AudioDeviceIOProcID?

        var exists: Bool { tapID.isValid || aggregateID.isValid }

        /// Destroys in the required order. Failures are logged, not thrown: there's nothing better to do mid-teardown.
        func destroy(label: String) {
            if aggregateID.isValid, let ioProcID {
                logIfFailed(AudioDeviceStop(aggregateID, ioProcID), "stop aggregate device", label)
                logIfFailed(AudioDeviceDestroyIOProcID(aggregateID, ioProcID), "destroy IOProc", label)
            }
            if aggregateID.isValid {
                logIfFailed(AudioHardwareDestroyAggregateDevice(aggregateID), "destroy aggregate device", label)
            }
            if tapID.isValid {
                logIfFailed(AudioHardwareDestroyProcessTap(tapID), "destroy process tap", label)
            }
            Log.routing.info("Stopped routing \(label, privacy: .public) (tap \(tapID), aggregate \(aggregateID))")
        }

        private func logIfFailed(_ status: OSStatus, _ operation: String, _ label: String) {
            guard status != noErr else { return }
            Log.routing.error("""
                \(label, privacy: .public): \(operation, privacy: .public) failed: \
                \(CoreAudioError.describe(status), privacy: .public)
                """)
        }
    }
}

// MARK: - Errors

/// Why a route couldn't start. The Router shows `description` as the rule's error status.
enum RouteError: Error, Equatable, CustomStringConvertible {
    /// The output device isn't connected (right now).
    case outputDeviceNotFound(uid: String)
    /// A HAL call failed at a given step.
    case failed(Step, status: OSStatus)

    enum Step: String, Sendable {
        case createTap = "create process tap"
        case createAggregate = "create aggregate device"
        case waitForAggregate = "wait for aggregate device"
        case createIOProc = "create IOProc"
        case startDevice = "start aggregate device"
    }

    var description: String {
        switch self {
        case .outputDeviceNotFound(let uid): "Output device not connected (\(uid))"
        case .failed(let step, let status): "Couldn't \(step.rawValue): \(CoreAudioError.describe(status))"
        }
    }

    static func check(_ step: Step, _ status: OSStatus) throws(RouteError) {
        guard status == noErr else { throw .failed(step, status: status) }
    }
}
