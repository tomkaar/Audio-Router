@testable import AudioRouter

/// Test double for `AudioBackend`: records every route the Router starts and whether it was stopped, and can be told
/// to fail. No HAL calls, so Router tests run anywhere, fast, without muting real apps.
final class FakeBackend: AudioBackend {
    /// Return an error to make `startRoute` fail for that target/device (nil = succeed).
    var failure: (RouteSession.Target, String) -> RouteError? = { _, _ in nil }

    /// Every route ever started, in order (stopped ones included).
    private(set) var started: [FakeRoute] = []

    /// Routes started and not yet stopped.
    var running: [FakeRoute] { started.filter { !$0.isStopped } }

    func startRoute(target: RouteSession.Target, outputUID: String, volume: Double) throws(RouteError) -> any ActiveRoute {
        if let error = failure(target, outputUID) { throw error }
        let route = FakeRoute(target: target, outputUID: outputUID, volume: volume)
        started.append(route)
        return route
    }
}

final class FakeRoute: ActiveRoute {
    let target: RouteSession.Target
    let outputUID: String
    private(set) var isStopped = false
    private(set) var stopCount = 0
    /// The volume it started with, then every change, in order.
    private(set) var volumeHistory: [Double]
    var volume: Double { volumeHistory.last ?? 1 }

    init(target: RouteSession.Target, outputUID: String, volume: Double = 1) {
        self.target = target
        self.outputUID = outputUID
        self.volumeHistory = [volume]
    }

    func setVolume(_ volume: Double) {
        volumeHistory.append(volume)
    }

    func stop() {
        isStopped = true
        stopCount += 1
    }
}

/// Test double for `SystemVolumeControl`: a pretend default output, so API tests never change the real volume.
/// Set `current` to nil for "no default output", or its `volume`/`muted` to nil for a device without that control.
@MainActor
final class FakeSystemVolume: SystemVolumeControl {
    var current: SystemVolume? = SystemVolume(deviceUID: "FakeSpeakers", deviceName: "Fake Speakers", volume: 0.5, muted: false)

    func read() -> SystemVolume? { current }

    func setVolume(_ volume: Double) throws(SystemVolumeError) {
        guard current != nil else { throw .noDefaultOutput }
        guard current?.volume != nil else { throw .unsupported("Fake Speakers has no volume control AudioRouter can set") }
        current?.volume = volume
    }

    func setMuted(_ muted: Bool) throws(SystemVolumeError) {
        guard current != nil else { throw .noDefaultOutput }
        guard current?.muted != nil else { throw .unsupported("Fake Speakers has no mute AudioRouter can set") }
        current?.muted = muted
    }
}
