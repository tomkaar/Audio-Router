import CoreAudio
import Foundation

/// One app routed to one output device. Owns three HAL resources, created in this order:
///
///   1. **Process tap**: captures the app's audio. With `.mutedWhenTapped`, the app's normal output goes silent while
///      we read the tap, which is what *moves* the audio instead of duplicating it.
///   2. **Private aggregate device**: a virtual device made of the real output device plus the tap. The tap shows
///      up as an input stream, the real device as the output. "Private" = only visible to our process.
///   3. **IOProc**: our callback, run by the HAL on every audio cycle, copying tap input → device output.
///
/// Teardown is the reverse: stop the IOProc
/// before destroying the device it runs on, and destroy the aggregate before the tap it contains.
///
/// Two kinds of target (decided in step 1.6, see docs/spike-notes.md): bundle IDs (the default, survives relaunches) and
/// process objects (for audio played by shared system helpers like Safari's WebKit GPU process).
/// Step 2.2 hardens this spike-quality version (preferred stereo channels, async teardown, typed errors).
///
/// Not `@MainActor` on purpose: the IOProc closure is created in `start()`, and a closure created in a main-actor
/// context would inherit that isolation, and Swift 6 would trap when the audio thread calls it.
final class RouteSession {
    /// What to tap.
    enum Target: Sendable, CustomStringConvertible {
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

    private var tapID = AudioObjectID.unknown
    private var aggregateID = AudioObjectID.unknown
    private var ioProcID: AudioDeviceIOProcID?
    /// The HAL calls our IOProc block on this high-priority queue.
    private let ioQueue = DispatchQueue(label: "com.tommyk.AudioRouter.io", qos: .userInteractive)

    /// Builds and starts the route. On failure, everything created so far is torn down before the error is rethrown.
    convenience init(bundleID: String, outputUID: String) throws {
        try self.init(target: .bundleIDs([bundleID]), outputUID: outputUID)
    }

    init(target: Target, outputUID: String) throws {
        self.target = target
        self.outputUID = outputUID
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

    private func start() throws {
        // Resolve the output's *current* device ID from its stable UID, right before use.
        guard let outputID = try AudioObjectID.deviceID(forUID: outputUID) else {
            throw CoreAudioError(status: kAudioHardwareBadDeviceError, operation: "find output device \(outputUID)")
        }
        let outputIsBluetooth = AudioDevice.Transport(rawValue: (try? outputID.readTransportType()) ?? 0).isBluetooth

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
        tapDescription.name = "AudioRouter tap: \(target)"
        tapDescription.muteBehavior = .mutedWhenTapped                      // silence the original output while tapped
        tapDescription.isPrivate = true                                     // invisible to other processes

        var tapID = AudioObjectID.unknown
        try CoreAudioError.check(AudioHardwareCreateProcessTap(tapDescription, &tapID), "create process tap")
        self.tapID = tapID

        // Diagnostic only (experiment 1.5e). Failure must not stop the route, but it must be visible.
        do {
            let format: AudioStreamBasicDescription = try tapID.read(kAudioTapPropertyFormat)
            Log.routing.info("""
                Tap \(tapID) for \(self.target, privacy: .public): \(format.mSampleRate) Hz, \
                \(format.mChannelsPerFrame) ch, format flags 0x\(String(format.mFormatFlags, radix: 16), privacy: .public)
                """)
        } catch {
            Log.routing.error("Tap \(tapID) format unreadable: \(String(describing: error), privacy: .public)")
        }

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
                // rhythmic crackle.
                [kAudioSubTapUIDKey: tapDescription.uuid.uuidString, kAudioSubTapDriftCompensationKey: !outputIsBluetooth],
            ],
        ]

        var aggregateID = AudioObjectID.unknown
        try CoreAudioError.check(
            AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID), "create aggregate device"
        )
        self.aggregateID = aggregateID

        // 3. A new aggregate takes a moment to come alive. Starting it too early fails.
        guard aggregateID.waitUntilAlive(timeout: 2) else {
            throw CoreAudioError(status: kAudioHardwareNotRunningError, operation: "wait for aggregate to come alive",
                                 objectID: aggregateID)
        }

        // Diagnostic (experiments 1.5e/f): does the aggregate include the output device's input (mic) streams?
        let inputStreams = (try? aggregateID.readStreams(scope: .input).count).map(String.init) ?? "?"
        let outputStreams = (try? aggregateID.readStreams(scope: .output).count).map(String.init) ?? "?"
        let sampleRate = (try? aggregateID.read(kAudioDevicePropertyNominalSampleRate, as: Float64.self))
            .map { "\($0)" } ?? "?"
        Log.routing.info("""
            Aggregate \(aggregateID): \(inputStreams, privacy: .public) input / \(outputStreams, privacy: .public) \
            output streams, \(sampleRate, privacy: .public) Hz
            """)

        // 4. IOProc. The block captures only `stats` (Sendable, lock-free): never `self`, never main-actor state.
        //    `@Sendable` guarantees the closure has no actor isolation of its own.
        let stats = self.stats
        var procID: AudioDeviceIOProcID?
        try CoreAudioError.check(
            AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { @Sendable _, input, _, output, _ in
                AudioCopy.copyTapToOutput(input: input, output: output, stats: stats)
            },
            "create IOProc", objectID: aggregateID
        )
        self.ioProcID = procID

        // 5. Go.
        try CoreAudioError.check(AudioDeviceStart(aggregateID, procID), "start aggregate device", objectID: aggregateID)

        Log.routing.info("""
            Routing \(self.target, privacy: .public) → \(self.outputUID, privacy: .public) \
            (tap \(tapID), aggregate \(aggregateID), bluetooth: \(outputIsBluetooth))
            """)
    }

    // MARK: - Stop

    /// Tears down whatever exists, in reverse order. Safe to call more than once.
    ///
    /// Spike version: runs synchronously on the caller's thread. `AudioDeviceDestroyIOProcID` waits for a running
    /// callback to finish (at most one cycle, about 10 ms). Step 2.2 moves teardown off the main thread.
    func stop() {
        if aggregateID.isValid, let procID = ioProcID {
            logIfFailed(AudioDeviceStop(aggregateID, procID), "stop aggregate device")
            logIfFailed(AudioDeviceDestroyIOProcID(aggregateID, procID), "destroy IOProc")
        }
        ioProcID = nil

        if aggregateID.isValid {
            logIfFailed(AudioHardwareDestroyAggregateDevice(aggregateID), "destroy aggregate device")
            Log.routing.info("Stopped routing \(self.target, privacy: .public) (aggregate \(self.aggregateID))")
        }
        aggregateID = .unknown

        if tapID.isValid {
            logIfFailed(AudioHardwareDestroyProcessTap(tapID), "destroy process tap")
        }
        tapID = .unknown
    }

    private func logIfFailed(_ status: OSStatus, _ operation: String) {
        guard status != noErr else { return }
        Log.routing.error("\(operation, privacy: .public) failed: \(CoreAudioError.describe(status), privacy: .public)")
    }
}
