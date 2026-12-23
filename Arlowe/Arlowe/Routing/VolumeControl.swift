import Synchronization

/// One route's volume, handed from the main actor to the real-time IOProc without locks.
///
/// Two gains, both stored as the bit pattern of a `Float` in a `UInt32` atomic (there's no atomic `Float`):
///   - **target**: written by the main actor whenever the user changes the volume.
///   - **current**: the gain the IOProc used at the end of its last buffer. Only the IOProc touches it.
///
/// Each audio cycle, the IOProc asks `nextRamp()` for (current → target) and fades linearly across that buffer
/// (≈10 ms). Jumping straight to the new gain between two samples would put a step in the waveform, which you hear
/// as a click ("zipper noise" when it happens repeatedly, e.g. while holding a volume key).
///
/// **Level vs gain.** The user sets a *level* from 0 to 1. Loudness is perceived roughly logarithmically, so a
/// linear gain would make the bottom half of the range seem to do nothing and 50% sound barely quieter than 100%.
/// `gain = level²` is a simple, common approximation: 50% → gain 0.25 (−12 dB), which sounds about half as loud.
final class VolumeControl: Sendable {
    private let targetBits: Atomic<UInt32>
    private let currentBits: Atomic<UInt32>

    /// Starts at `level` without a ramp, so a new route plays at the right volume from its first sample.
    init(level: Double) {
        let bits = Self.gain(forLevel: level).bitPattern
        targetBits = Atomic(bits)
        currentBits = Atomic(bits)
    }

    /// Main actor: the new volume, applied by the IOProc from its next buffer on.
    func setLevel(_ level: Double) {
        targetBits.store(Self.gain(forLevel: level).bitPattern, ordering: .relaxed)
    }

    /// IOProc: the gains to fade between in this buffer. Afterwards the target counts as reached.
    /// Real-time safe: two atomic loads and a store.
    func nextRamp() -> (from: Float, to: Float) {
        let to = Float(bitPattern: targetBits.load(ordering: .relaxed))
        let from = Float(bitPattern: currentBits.load(ordering: .relaxed))
        if from != to { currentBits.store(to.bitPattern, ordering: .relaxed) }
        return (from, to)
    }

    /// The perceptual curve: level 0…1 → gain 0…1. Out-of-range levels are clamped; NaN/∞ count as full volume
    /// (never silence an app by accident).
    static func gain(forLevel level: Double) -> Float {
        guard level.isFinite else { return 1 }
        let clamped = min(max(level, 0), 1)
        return Float(clamped * clamped)
    }
}
