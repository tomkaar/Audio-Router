import Synchronization

/// Counters written by the real-time audio thread and read by the UI or a timer.
///
/// The audio thread must never take a lock, allocate memory or log (any of those can block, and a blocked audio
/// thread is an audible glitch). `Atomic` values are lock-free: a single CPU instruction to update, safe to read from
/// any thread. `.relaxed` ordering is enough because each counter stands alone; nothing else depends on the order of
/// the writes.
final class IOStats: Sendable {
    let callbackCount = Atomic<Int>(0)
    let inputBufferCount = Atomic<Int>(0)
    let outputBufferCount = Atomic<Int>(0)
    /// Channels in the tap buffer (the last input buffer).
    let tapChannels = Atomic<Int>(0)
    /// Channels in the first output buffer.
    let outputChannels = Atomic<Int>(0)
    let framesPerCallback = Atomic<Int>(0)
    /// Highest absolute sample value seen since the last `snapshot()`, stored as the Float's bit pattern (Atomic has
    /// no Float support, but UInt32 bits round-trip exactly).
    private let peakBits = Atomic<UInt32>(0)

    /// Raises the stored peak if `value` is higher. A compare-and-swap loop: lock-free, so it's safe on the audio thread.
    func recordPeak(_ value: Float) {
        var current = peakBits.load(ordering: .relaxed)
        while value > Float(bitPattern: current) {
            let (exchanged, original) = peakBits.compareExchange(
                expected: current, desired: value.bitPattern, ordering: .relaxed
            )
            if exchanged { return }
            current = original
        }
    }

    struct Snapshot: Sendable, CustomStringConvertible {
        let callbacks: Int
        let inputBuffers: Int
        let outputBuffers: Int
        let tapChannels: Int
        let outputChannels: Int
        let frames: Int
        let peak: Float

        var description: String {
            let peakText = peak == 0 ? "SILENT" : String(format: "%.3f", peak)
            return "callbacks \(callbacks) · in \(inputBuffers) buf (tap \(tapChannels) ch) · "
                + "out \(outputBuffers) buf (\(outputChannels) ch) · \(frames) frames · peak \(peakText)"
        }
    }

    /// Reads everything. The peak resets to 0 so each snapshot covers the time since the previous one.
    func snapshot() -> Snapshot {
        Snapshot(
            callbacks: callbackCount.load(ordering: .relaxed),
            inputBuffers: inputBufferCount.load(ordering: .relaxed),
            outputBuffers: outputBufferCount.load(ordering: .relaxed),
            tapChannels: tapChannels.load(ordering: .relaxed),
            outputChannels: outputChannels.load(ordering: .relaxed),
            frames: framesPerCallback.load(ordering: .relaxed),
            peak: Float(bitPattern: peakBits.exchange(0, ordering: .relaxed))
        )
    }
}
