import CoreAudio
import Foundation
import Testing
@testable import Arlowe
@testable import ArloweAudio
@testable import ArloweCore

struct OrphanCleanupTests {
    @Test func onlyOurAggregatesAreLeftovers() {
        #expect(OrphanCleanup.isLeftover(name: "Arlowe-com.apple.Music", classID: kAudioAggregateDeviceClassID))
        #expect(!OrphanCleanup.isLeftover(name: "Multi-Output Device", classID: kAudioAggregateDeviceClassID))
        // A real device that happens to have our prefix is not ours to destroy.
        #expect(!OrphanCleanup.isLeftover(name: "Arlowe-ish speakers", classID: kAudioDeviceClassID))
    }

    /// The step 2.7 probe as a test: a *public* aggregate is visible to everyone and outlives its creator, so the
    /// sweep must find and destroy it. Creates one for a moment (no tap, nothing audible) and always removes it.
    @Test func destroysAPublicLeftover() throws {
        let outputUID = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: AudioDevice.ownAggregatePrefix + "test-leftover",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
        ]
        var aggregateID = AudioObjectID.unknown
        try #require(AudioHardwareCreateAggregateDevice(description as CFDictionary, &aggregateID) == noErr)
        // Safety net if the sweep fails: never leave a test device in Audio MIDI Setup.
        var destroyed = 0
        defer { if destroyed == 0 { AudioHardwareDestroyAggregateDevice(aggregateID) } }

        // The device list updates asynchronously (the probe saw the same lag after a destroy), so wait until this
        // process's list actually contains the new device before sweeping.
        let deadline = Date().addingTimeInterval(2)
        while (try? AudioObjectID.readDeviceList().contains(aggregateID)) != true, Date() < deadline {
            CFRunLoopRunInMode(.defaultMode, 0.01, false)
        }
        try #require(try AudioObjectID.readDeviceList().contains(aggregateID))
        destroyed = OrphanCleanup.destroyLeftoverAggregates()
        #expect(destroyed >= 1)
    }
}

@MainActor
struct ShutdownTests {
    @Test func runsStepsOnceInOrder() {
        let shutdown = Shutdown(handleSignals: false)
        var calls: [String] = []
        shutdown.onTerminate { calls.append("router") }
        shutdown.onTerminate { calls.append("monitors") }

        shutdown.run(reason: "test")
        shutdown.run(reason: "again")   // e.g. a signal arriving during quit
        #expect(calls == ["router", "monitors"])
    }
}
