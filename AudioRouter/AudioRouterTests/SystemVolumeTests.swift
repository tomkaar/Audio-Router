import CoreAudio
import Testing
@testable import AudioRouter

/// The real HAL, read only: a test must never change the user's volume (the setters are covered through
/// FakeSystemVolume in APIRoutesTests).
@MainActor
struct SystemVolumeTests {
    @Test func readsTheDefaultOutput() throws {
        let current = try #require(CoreAudioSystemVolume().current)
        #expect(current.deviceUID == (try AudioObjectID.readDefaultOutputDevice().readDeviceUID()))
        #expect(!current.deviceName.isEmpty)
        if let volume = current.volume {
            #expect((0...1).contains(volume))
        }
    }
}
