import ArloweContracts
import CoreGraphics
import Foundation
import Testing
@testable import Arlowe

/// `data1` as the keyboard sends it: key type in bits 16–31, state (0x0A down, 0x0B up) in 8–15, repeat in bit 0.
private func data1(keyType: Int, down: Bool, repeating: Bool = false) -> Int {
    (keyType << 16) | ((down ? 0x0A : 0x0B) << 8) | (repeating ? 1 : 0)
}

struct VolumeKeyPressTests {
    @Test func decodesTheThreeVolumeKeys() {
        #expect(VolumeKeyPress(data1: data1(keyType: 0, down: true), flags: []) == .init(key: .up, isDown: true))
        #expect(VolumeKeyPress(data1: data1(keyType: 1, down: false), flags: []) == .init(key: .down, isDown: false))
        #expect(VolumeKeyPress(data1: data1(keyType: 7, down: true, repeating: true), flags: [])
                == .init(key: .mute, isDown: true, isRepeat: true))
    }

    /// Brightness (2), play/pause (16)…: not ours.
    @Test func otherMediaKeysAreNotVolumeKeys() {
        #expect(VolumeKeyPress(data1: data1(keyType: 2, down: true), flags: []) == nil)
        #expect(VolumeKeyPress(data1: data1(keyType: 16, down: true), flags: []) == nil)
        #expect(VolumeKeyPress(data1: (0 << 16) | (0x0C << 8), flags: []) == nil)  // an unknown state
    }

    @Test func modifiers() {
        let up = data1(keyType: 0, down: true)
        #expect(VolumeKeyPress(data1: up, flags: [.maskAlternate, .maskShift])?.fine == true)
        #expect(VolumeKeyPress(data1: up, flags: [.maskShift])?.fine == false)   // ⇧ alone: a plain press
        #expect(VolumeKeyPress(data1: up, flags: [.maskAlternate]) == nil)       // ⌥ alone: macOS opens Sound settings
        #expect(VolumeKeyPress(data1: up, flags: [.maskCommand]) == nil)
        #expect(VolumeKeyPress(data1: up, flags: [.maskControl]) == nil)
        #expect(VolumeKeyPress(data1: up, flags: [.maskSecondaryFn])?.fine == false)  // fn: irrelevant
    }
}

/// AppModel's side: when the tap runs, and what a key press does. Fakes for the tap, Accessibility and both volume
/// controls, so nothing real is touched.
@MainActor
struct VolumeKeysModelTests {
    let accessibility = FakeAccessibility()
    let keyTap = FakeVolumeKeyTap()
    let activeVolume = FakeDeviceVolume(target: nil, current: nil)
    let hud = FakeVolumeHUD()
    let model: AppModel
    let earpods = DeviceVolume(deviceUID: "earpods", deviceName: "EarPods", volume: 0.5, muted: false)

    init() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "VolumeKeysTests-\(UUID().uuidString)")
        model = AppModel(
            permission: AudioCapturePermission(preflight: { 0 }),
            store: RulesStore(fileURL: folder.appending(path: "settings.json")),
            devices: FakeDeviceMonitor(),
            processes: FakeProcessMonitor(),
            backend: FakeBackend(),
            systemVolume: FakeDeviceVolume(),
            activeDeviceVolume: activeVolume,
            accessibility: accessibility.permission(),
            keyTap: keyTap,
            hud: hud
        )
        model.start(requestPermission: false, permissionPollInterval: nil)
    }

    private func setActive(_ uid: String = "earpods") throws {
        try model.store.setActiveAudioDevice(ActiveAudioDevice(deviceUID: uid, deviceName: "EarPods"))
    }

    // MARK: When the tap runs

    @Test func theTapRunsOnlyWithAnActiveDeviceAndAccessibility() async throws {
        #expect(!keyTap.isRunning)
        #expect(model.volumeKeys == .off)

        try setActive()
        #expect(await waitUntil { model.volumeKeys == .needsAccessibility })
        #expect(!keyTap.isRunning)

        accessibility.trusted = true
        model.accessibility.refresh()  // what the 5 s poll does
        #expect(await waitUntil { model.volumeKeys == .active })
        #expect(keyTap.isRunning)

        try model.store.setActiveAudioDevice(nil)
        #expect(await waitUntil { model.volumeKeys == .off })
        #expect(!keyTap.isRunning)
    }

    /// Revoked in System Settings while running: the tap goes at the next poll.
    @Test func losingAccessibilityStopsTheTap() async throws {
        accessibility.trusted = true
        model.accessibility.refresh()
        try setActive()
        #expect(await waitUntil { keyTap.isRunning })

        accessibility.trusted = false
        model.accessibility.refresh()
        #expect(await waitUntil { !keyTap.isRunning })
        #expect(model.volumeKeys == .needsAccessibility)
    }

    @Test func quittingStopsTheTap() async throws {
        accessibility.trusted = true
        model.accessibility.refresh()
        try setActive()
        #expect(await waitUntil { keyTap.isRunning })
        model.stop()
        #expect(!keyTap.isRunning)
    }

    // MARK: What a press does

    @Test func aPressChangesTheActiveDeviceAndIsTaken() throws {
        try setActive()
        activeVolume.current = earpods
        #expect(model.handleVolumeKey(.init(key: .up, isDown: true)))
        #expect(activeVolume.current?.volume == 9.0 / 16)
        #expect(model.handleVolumeKey(.init(key: .up, isDown: true, isRepeat: true)))  // held: keeps going
        #expect(activeVolume.current?.volume == 10.0 / 16)
        #expect(model.handleVolumeKey(.init(key: .down, isDown: true, fine: true)))
        #expect(activeVolume.current?.volume == 39.0 / 64)
        #expect(model.handleVolumeKey(.init(key: .mute, isDown: true)))
        #expect(activeVolume.current?.muted == true)
    }

    /// With the overlay turned off, presses still change the level, just without showing it.
    @Test func noOverlayWhenTheSettingIsOff() throws {
        try setActive()
        try model.store.setSettings(Settings(showVolumeHUD: false))
        activeVolume.current = earpods
        #expect(model.handleVolumeKey(.init(key: .up, isDown: true)))
        #expect(activeVolume.log.count == 1)
        #expect(hud.shown.isEmpty)
    }

    /// Key up: taken with its key down (macOS shouldn't see half a press), but changes nothing.
    @Test func keyUpIsTakenButDoesNothing() throws {
        try setActive()
        activeVolume.current = earpods
        #expect(model.handleVolumeKey(.init(key: .up, isDown: false)))
        #expect(activeVolume.log.isEmpty)
        #expect(hud.shown.isEmpty)
    }

    /// Each press we take shows the overlay with the level *after* it; keys macOS gets show nothing of ours.
    @Test func takenPressesShowTheOverlayWithTheNewLevel() throws {
        try setActive()
        activeVolume.current = earpods
        _ = model.handleVolumeKey(.init(key: .up, isDown: true))
        _ = model.handleVolumeKey(.init(key: .mute, isDown: true))
        let level: Double = 9.0 / 16
        let levels: [Double?] = hud.shown.map(\.volume)
        let mutes: [Bool?] = hud.shown.map(\.muted)
        #expect(levels == [level, level])
        #expect(mutes == [false, true])

        activeVolume.current = nil  // unplugged: macOS's own overlay
        _ = model.handleVolumeKey(.init(key: .up, isDown: true))
        #expect(hud.shown.count == 2)
    }

    /// The overlay says the name the user gave the device, not macOS's (the reading comes with macOS's).
    @Test func overlayShowsTheDevicesCustomName() throws {
        try setActive()
        activeVolume.current = earpods
        try model.store.setName("Desk", deviceUID: "earpods", deviceName: "EarPods")
        _ = model.handleVolumeKey(.init(key: .up, isDown: true))
        #expect(hud.shown.map(\.deviceName) == ["Desk"])
    }

    /// The overlay goes where the setting says, read at each press (a change applies to the next one).
    @Test func overlayShowsAtTheSettingsPosition() throws {
        try setActive()
        activeVolume.current = earpods
        _ = model.handleVolumeKey(.init(key: .up, isDown: true))
        try model.store.setSettings(Settings(volumeHUDPosition: .topLeft))
        _ = model.handleVolumeKey(.init(key: .up, isDown: true))
        #expect(hud.positions == [.topRight, .topLeft])
    }

    /// Whenever we can't do what the key asks, macOS gets it: the keys never just stop working.
    @Test func keysWeCantHandleGoToMacOS() throws {
        let up = VolumeKeyPress(key: .up, isDown: true)
        activeVolume.current = earpods
        #expect(!model.handleVolumeKey(up))                       // no active device

        try setActive()
        activeVolume.current = nil
        #expect(!model.handleVolumeKey(up))                       // unplugged

        activeVolume.current = DeviceVolume(deviceUID: "other", deviceName: "Other", volume: 0.5, muted: false)
        #expect(!model.handleVolumeKey(up))                       // still describing another device

        activeVolume.current = DeviceVolume(deviceUID: "earpods", deviceName: "EarPods", volume: nil, muted: false)
        #expect(!model.handleVolumeKey(up))                       // no volume control (HDMI)…
        #expect(model.handleVolumeKey(.init(key: .mute, isDown: true)))  // …but it can mute
        #expect(activeVolume.log == ["mute"])
    }

    @Test func eventsReachTheModelThroughTheTap() async throws {
        accessibility.trusted = true
        model.accessibility.refresh()
        try setActive()
        activeVolume.current = earpods
        #expect(await waitUntil { keyTap.isRunning })
        #expect(keyTap.send(.init(key: .down, isDown: true)))
        #expect(activeVolume.current?.volume == 7.0 / 16)
    }
}

struct VolumeHUDViewTests {
    /// A 1000×800 visible frame starting at (100, 50): left, middle and right along its top, 12 from the edges.
    @Test func frameFollowsThePosition() {
        let visible = CGRect(x: 100, y: 50, width: 1000, height: 800)
        let size = CGSize(width: 280, height: 70)
        func x(_ position: VolumeHUDPosition) -> CGFloat {
            VolumeHUDController.frame(size: size, at: position, in: visible).minX
        }
        #expect(x(.topLeft) == 112)
        #expect(x(.topMiddle) == 460)   // 100 + 500 − 140: centred
        #expect(x(.topRight) == 808)    // 1100 − 280 − 12
        for position in VolumeHUDPosition.allCases {
            let frame = VolumeHUDController.frame(size: size, at: position, in: visible)
            #expect(frame.maxY == 838)  // 850 − 12: under the menu bar
            #expect(frame.size == size)
        }
    }

    @Test func segmentsFillWholeThenPartial() {
        #expect(VolumeHUDView.fills(level: 0, segments: 4) == [0, 0, 0, 0])
        #expect(VolumeHUDView.fills(level: 0.5, segments: 4) == [1, 1, 0, 0])
        #expect(VolumeHUDView.fills(level: 0.625, segments: 4) == [1, 1, 0.5, 0])
        #expect(VolumeHUDView.fills(level: 1, segments: 4) == [1, 1, 1, 1])
        #expect(VolumeHUDView.fills(level: 9.0 / 16).filter { $0 == 1 }.count == 9)  // one segment per press
    }

    @Test func symbolFollowsLevelAndMute() {
        func symbol(_ volume: Double?, muted: Bool? = false) -> String {
            VolumeHUDView.symbol(for: DeviceVolume(deviceUID: "d", deviceName: "D", volume: volume, muted: muted))
        }
        #expect(symbol(0.8, muted: true) == "speaker.slash.fill")
        #expect(symbol(0) == "speaker.slash.fill")
        #expect(symbol(0.2) == "speaker.wave.1.fill")
        #expect(symbol(0.5) == "speaker.wave.2.fill")
        #expect(symbol(1) == "speaker.wave.3.fill")
        #expect(symbol(nil) == "speaker.slash.fill")  // no volume control: only mute is known
    }
}
