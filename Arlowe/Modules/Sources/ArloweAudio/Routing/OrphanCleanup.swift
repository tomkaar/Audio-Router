import ArloweCore
import CoreAudio

/// Launch-time sweep: destroys any `Arlowe-*` aggregate device this process can see.
///
/// What it can and can't catch (probe in step 2.7, see the spike notes (docs/spike-notes.md, in git history before 2026-12-23)):
///   - Our aggregates are **private**: only the process that created them can see them, and the HAL doesn't keep them
///     past that process's life. A relaunched Arlowe Audio Router can't see a crashed instance's aggregates, so this sweep
///     can't (and doesn't need to) clean those.
///   - A **public** aggregate survives `kill -9` of its creator and stays in Audio MIDI Setup until destroyed. That is
///     what this sweep removes. We never create public ones, so this is insurance: an older build, a bug, or an
///     experiment that forgot to set the private flag.
public enum OrphanCleanup {
    /// Destroys every visible aggregate named `Arlowe-*`. Call at launch, before any route starts (afterwards it
    /// would destroy our own live routes). Returns how many it destroyed.
    @discardableResult
    public static func destroyLeftoverAggregates() -> Int {
        let deviceIDs: [AudioDeviceID]
        do {
            deviceIDs = try AudioObjectID.readDeviceList()
        } catch {
            Log.routing.error("Orphan cleanup couldn't read devices: \(String(describing: error), privacy: .public)")
            return 0
        }

        var destroyed = 0
        for deviceID in deviceIDs {
            guard let name = try? deviceID.readName(),
                  let classID = try? deviceID.readClassID(),
                  isLeftover(name: name, classID: classID)
            else { continue }

            let status = AudioHardwareDestroyAggregateDevice(deviceID)
            if status == noErr {
                destroyed += 1
                Log.routing.info("Destroyed leftover aggregate \(name, privacy: .public) (ID \(deviceID))")
            } else {
                Log.routing.error("Couldn't destroy leftover aggregate \(name, privacy: .public): \(CoreAudioError.describe(status), privacy: .public)")
            }
        }
        Log.routing.info("Orphan cleanup: \(destroyed) leftover aggregate(s) destroyed")
        return destroyed
    }

    /// Ours = an aggregate (not a user's device that happens to have the name) with our prefix.
    static func isLeftover(name: String, classID: AudioClassID) -> Bool {
        classID == kAudioAggregateDeviceClassID && name.hasPrefix(AudioDevice.ownAggregatePrefix)
    }
}
