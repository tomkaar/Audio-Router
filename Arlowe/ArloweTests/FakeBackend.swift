import ArloweContracts
import Observation
@testable import Arlowe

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

/// Test double for `DeviceVolumeControl`: a pretend device, so tests never change the real volume.
/// Set `current` to nil for "no device", or its `volume`/`muted` to nil for a device without that control.
/// `target` is only recorded: `current` doesn't follow it (tests set both as they need).
@MainActor
@Observable
final class FakeDeviceVolume: DeviceVolumeControl {
    var target: DeviceVolumeTarget?
    var current: DeviceVolume?
    /// Every set, in order: what reached the "device".
    private(set) var log: [String] = []
    /// What the "device" keeps for a level it's sent, like hardware with steps of its own (nil: exactly what's sent).
    var rounding: ((Double) -> Double)?

    init(target: DeviceVolumeTarget? = .systemDefault,
         current: DeviceVolume? = DeviceVolume(deviceUID: "FakeSpeakers", deviceName: "Fake Speakers", volume: 0.5, muted: false)) {
        self.target = target
        self.current = current
    }

    func setVolume(_ volume: Double) throws(DeviceVolumeError) {
        guard current != nil else { throw .noDevice("There's no default output device") }
        guard current?.volume != nil else { throw .unsupported("Fake Speakers has no volume control Arlowe Audio Router can set") }
        current?.volume = rounding?(volume) ?? volume
        log.append("volume \(volume)")
    }

    func setMuted(_ muted: Bool) throws(DeviceVolumeError) {
        guard current != nil else { throw .noDevice("There's no default output device") }
        guard current?.muted != nil else { throw .unsupported("Fake Speakers has no mute Arlowe Audio Router can set") }
        current?.muted = muted
        log.append(muted ? "mute" : "unmute")
    }
}

/// Test double for `VolumeKeyTapping`: never touches the real keyboard. `send` plays a key event through the handler,
/// as the real tap would while running.
@MainActor
final class FakeVolumeKeyTap: VolumeKeyTapping {
    var handler: (@MainActor (VolumeKeyPress) -> Bool)?
    private(set) var isRunning = false
    /// Pretend macOS refuses the tap (a stale Accessibility grant).
    var refuses = false

    func start() -> Bool {
        guard !refuses else { return false }
        isRunning = true
        return true
    }

    func stop() { isRunning = false }

    /// Returns whether the event was taken. Nothing is taken while not running.
    func send(_ press: VolumeKeyPress) -> Bool {
        guard isRunning else { return false }
        return handler?(press) ?? false
    }
}

/// A fake Accessibility status: `AccessibilityPermission(check:prompt:)` reads `trusted` and counts prompts, so a
/// test never shows the system dialog.
@MainActor
final class FakeAccessibility {
    var trusted = false
    private(set) var prompts = 0

    /// Captures `self` strongly: the fake may be a temporary (`FakeAccessibility().permission()`), and there's no
    /// cycle (the fake never holds the permission).
    func permission() -> AccessibilityPermission {
        AccessibilityPermission(check: { self.trusted }, prompt: { self.prompts += 1 })
    }
}

/// Test double for `VolumeHUDPresenting`: records what would have been shown, opens no window.
@MainActor
final class FakeVolumeHUD: VolumeHUDPresenting {
    private(set) var shown: [DeviceVolume] = []
    private(set) var positions: [VolumeHUDPosition] = []
    func show(_ volume: DeviceVolume, at position: VolumeHUDPosition) {
        shown.append(volume)
        positions.append(position)
    }
}
