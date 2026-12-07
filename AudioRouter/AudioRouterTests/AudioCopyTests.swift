import CoreAudio
import Foundation
import Testing
@testable import AudioRouter

/// Owns a C `AudioBufferList` and its sample memory, built from Swift arrays, for feeding `AudioCopy` in tests.
private final class TestBuffers {
    let list: UnsafeMutableAudioBufferListPointer
    private var storage: [UnsafeMutablePointer<Float>] = []

    init(_ buffers: [(channels: Int, samples: [Float])]) {
        // allocate(maximumBuffers:) traps on 0, but the HAL can hand us an empty list. Allocate space for at least one
        // buffer, then set the real count.
        list = AudioBufferList.allocate(maximumBuffers: max(buffers.count, 1))
        list.count = buffers.count
        for (index, buffer) in buffers.enumerated() {
            let memory = UnsafeMutablePointer<Float>.allocate(capacity: max(buffer.samples.count, 1))
            memory.initialize(from: buffer.samples, count: buffer.samples.count)
            storage.append(memory)
            list[index] = AudioBuffer(
                mNumberChannels: UInt32(buffer.channels),
                mDataByteSize: UInt32(buffer.samples.count * MemoryLayout<Float>.size),
                mData: memory
            )
        }
    }

    var pointer: UnsafeMutablePointer<AudioBufferList> { list.unsafeMutablePointer }

    func samples(_ index: Int) -> [Float] {
        let buffer = list[index]
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        return Array(UnsafeBufferPointer(start: buffer.mData!.assumingMemoryBound(to: Float.self), count: count))
    }

    deinit {
        storage.forEach { $0.deallocate() }
        free(list.unsafeMutablePointer)
    }
}

struct AudioCopyTests {
    private let garbage: Float = 7  // pre-filled into outputs to prove they get overwritten

    @Test func copiesTheTapWhichIsTheLastInputAndIgnoresTheMic() {
        // EarPods case: input = [mic (1 ch), tap (2 ch)], output = earbuds (2 ch).
        let input = TestBuffers([(1, [0.9, 0.9]), (2, [0.1, -0.5, 0.25, 0.375])])
        let output = TestBuffers([(2, [garbage, garbage, garbage, garbage])])
        let stats = IOStats()

        AudioCopy.copyTapToOutput(input: input.pointer, output: output.pointer, stats: stats)

        #expect(output.samples(0) == [0.1, -0.5, 0.25, 0.375])
        let snapshot = stats.snapshot()
        #expect(snapshot.callbacks == 1)
        #expect(snapshot.inputBuffers == 2)
        #expect(snapshot.tapChannels == 2)
        #expect(snapshot.outputChannels == 2)
        #expect(snapshot.frames == 2)
        #expect(snapshot.peak == 0.5)  // the loudest tap sample, not the mic's 0.9
    }

    @Test func placesStereoOnTheChosenPairOfAWiderDevice() {
        let input = TestBuffers([(2, [0.25, 0.5, 0.75, 1.0])])
        let output = TestBuffers([(4, [Float](repeating: garbage, count: 8))])

        AudioCopy.copyTapToOutput(input: input.pointer, output: output.pointer,
                                  leftChannel: 2, rightChannel: 3, stats: IOStats())

        #expect(output.samples(0) == [0, 0, 0.25, 0.5, 0, 0, 0.75, 1.0])
    }

    @Test func mixesDownToAMonoOutput() {
        let input = TestBuffers([(2, [0.25, 0.75])])
        let output = TestBuffers([(1, [garbage])])

        AudioCopy.copyTapToOutput(input: input.pointer, output: output.pointer, stats: IOStats())

        #expect(output.samples(0) == [0.5])
    }

    @Test func silencesExtraOutputBuffers() {
        let input = TestBuffers([(2, [0.25, 0.5])])
        let output = TestBuffers([(2, [garbage, garbage]), (2, [garbage, garbage])])

        AudioCopy.copyTapToOutput(input: input.pointer, output: output.pointer, stats: IOStats())

        #expect(output.samples(0) == [0.25, 0.5])
        #expect(output.samples(1) == [0, 0])
    }

    @Test func outputsSilenceWhenThereIsNoInput() {
        let input = TestBuffers([])
        let output = TestBuffers([(2, [garbage, garbage])])
        let stats = IOStats()

        AudioCopy.copyTapToOutput(input: input.pointer, output: output.pointer, stats: stats)

        #expect(output.samples(0) == [0, 0])
        #expect(stats.snapshot().peak == 0)
    }
}

struct IOStatsTests {
    @Test func peakKeepsTheMaximumAndResetsOnSnapshot() {
        let stats = IOStats()
        stats.recordPeak(0.5)
        stats.recordPeak(0.2)
        #expect(stats.snapshot().peak == 0.5)
        #expect(stats.snapshot().peak == 0)
    }
}

struct RouteSessionTests {
    /// Fails before touching any HAL resource (no tap, nothing muted), so it's safe in unit tests.
    @Test func unknownOutputDeviceThrowsATypedError() {
        let error = #expect(throws: RouteError.self) {
            _ = try RouteSession(bundleID: "com.apple.Music", outputUID: "no-such-device-uid")
        }
        #expect(error == .outputDeviceNotFound(uid: "no-such-device-uid"))
    }

    @Test func errorDescriptionsNameTheStep() {
        #expect(RouteError.failed(.createTap, status: kAudioHardwareBadObjectError).description
                == "Couldn't create process tap: '!obj' (560947818)")
        #expect(RouteError.outputDeviceNotFound(uid: "x").description == "Output device not connected (x)")
    }

    @Test func destroyingNothingIsSafe() {
        let empty = RouteSession.Resources()
        #expect(!empty.exists)
        empty.destroy(label: "test")  // must not touch the HAL or crash
    }

    @Test func partialResourcesStillCountAsExisting() {
        // A start that failed after creating the tap must still be torn down.
        var resources = RouteSession.Resources()
        resources.tapID = 42
        #expect(resources.exists)
    }
}

struct PreferredStereoChannelsTests {
    @Test func defaultOutputHasAValidStereoPair() throws {
        let device = try AudioObjectID.readDefaultOutputDevice()
        let channels = try device.readOutputChannelCount()
        let stereo = device.readPreferredStereoChannels()

        #expect(stereo.left != stereo.right)
        #expect((0..<channels).contains(stereo.left))
        #expect((0..<channels).contains(stereo.right))
    }

    @Test func unknownObjectFallsBackToFirstPair() {
        let stereo = AudioObjectID.unknown.readPreferredStereoChannels()
        #expect(stereo == (0, 1))
    }
}
