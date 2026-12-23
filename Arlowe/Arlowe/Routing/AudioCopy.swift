import CoreAudio
import Foundation

/// The work done on every audio cycle (roughly every 10 ms): move the tapped app audio into the output device's buffer.
///
/// ## Where the audio is
/// Our aggregate device contains one real output device plus one tap. On each cycle the HAL gives us:
///   - **input buffers**: first any hardware input streams of the output device (the EarPods' mic!), then the
///     **tap**, always last. A stereo-mixdown tap is one interleaved buffer: L R L R …
///   - **output buffers**: the output device's streams. Whatever we leave in them gets played.
///
/// So the rule is: the tap is `inputs.last`, because our aggregate always has exactly one tap.
///
/// ## Real-time rules
/// This runs on the HAL's high-priority I/O thread. It must finish well within the cycle and must not block: no memory
/// allocation (no arrays, no strings), no locks, no logging, no Objective-C messaging, no async/await. Only raw pointer
/// loops, `memset`, and lock-free atomics (`IOStats`, `VolumeControl`).
///
/// ## Volume
/// Every sample is multiplied by a gain that moves linearly from `gain.from` (first frame) towards `gain.to` across
/// the buffer; the next buffer starts at `gain.to`. So a volume change becomes a ~10 ms fade instead of a click.
enum AudioCopy {
    /// - Parameters:
    ///   - leftChannel/rightChannel: where stereo lands on outputs with more than 2 channels. The spike uses 0/1;
    ///     step 2.2 passes the device's preferred stereo pair.
    ///   - gain: fade from → to across this buffer (`VolumeControl.nextRamp()`); (1, 1) leaves samples unchanged.
    static func copyTapToOutput(
        input: UnsafePointer<AudioBufferList>,
        output: UnsafeMutablePointer<AudioBufferList>,
        leftChannel: Int = 0,
        rightChannel: Int = 1,
        gain: (from: Float, to: Float) = (1, 1),
        stats: IOStats
    ) {
        // UnsafeMutableAudioBufferListPointer is a zero-cost view over the C struct's variable-length buffer array.
        // The mutable cast is only for the API; we never write to the input.
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)

        stats.callbackCount.add(1, ordering: .relaxed)
        stats.inputBufferCount.store(inputs.count, ordering: .relaxed)
        stats.outputBufferCount.store(outputs.count, ordering: .relaxed)

        // Start from silence everywhere: anything we don't explicitly fill must not play leftover garbage.
        for buffer in outputs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }

        guard let tap = inputs.last, let tapData = tap.mData,
              let out = outputs.first, let outData = out.mData else { return }

        // Samples are 32-bit floats, interleaved within each buffer (the tap's and the device's standard format).
        let tapSamples = tapData.assumingMemoryBound(to: Float.self)
        let outSamples = outData.assumingMemoryBound(to: Float.self)
        let tapChannels = max(1, Int(tap.mNumberChannels))
        let outChannels = max(1, Int(out.mNumberChannels))
        let frames = min(
            Int(tap.mDataByteSize) / MemoryLayout<Float>.size / tapChannels,
            Int(out.mDataByteSize) / MemoryLayout<Float>.size / outChannels
        )

        stats.tapChannels.store(tapChannels, ordering: .relaxed)
        stats.outputChannels.store(outChannels, ordering: .relaxed)
        stats.framesPerCallback.store(frames, ordering: .relaxed)

        let left = min(max(leftChannel, 0), outChannels - 1)
        let right = min(max(rightChannel, 0), outChannels - 1)
        var peak: Float = 0
        // Gain step per frame; 0 when the volume isn't changing (the common case).
        let gainStep = frames > 0 ? (gain.to - gain.from) / Float(frames) : 0

        for frame in 0..<frames {
            let tapBase = frame * tapChannels
            let outBase = frame * outChannels
            let g = gain.from + gainStep * Float(frame)

            if tapChannels == outChannels {
                // Same layout: plain copy.
                for channel in 0..<tapChannels {
                    let sample = tapSamples[tapBase + channel] * g
                    outSamples[outBase + channel] = sample
                    peak = max(peak, abs(sample))
                }
            } else {
                // Different layout: take L/R (mono input → same sample on both) and place them on the chosen pair.
                let l = tapSamples[tapBase] * g
                let r = tapChannels > 1 ? tapSamples[tapBase + 1] * g : l
                if left == right {
                    outSamples[outBase + left] = (l + r) * 0.5  // Mono output: mix down.
                } else {
                    outSamples[outBase + left] = l
                    outSamples[outBase + right] = r
                }
                peak = max(peak, abs(l), abs(r))
            }
        }

        stats.recordPeak(peak)  // after the gain: what the device actually plays
    }
}
