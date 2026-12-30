import CoreAudio
import Foundation
import Testing
@testable import Arlowe

/// What the menu bar panel's controls do (`AppModel.setDeviceVolume`, `toggleDeviceMute`). Fake volume watchers for
/// every device: a test must never change the real volume.
/// What reached a default-device writer (input or output) instead of the HAL: tests must never change the real defaults.
@MainActor final class DeviceWrites {
    var ids: [AudioDeviceID] = []
}

@MainActor
struct StatusPanelTests {
    let model: AppModel
    let speakers: AudioDevice
    let inputWrites = DeviceWrites()

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "StatusPanelTests-\(UUID().uuidString)")
        model = AppModel(
            permission: AudioCapturePermission(preflight: { 0 }),
            store: RulesStore(fileURL: folder.appending(path: "settings.json")),
            backend: FakeBackend(),
            systemVolume: FakeDeviceVolume(),
            activeDeviceVolume: FakeDeviceVolume(target: nil, current: nil),
            accessibility: FakeAccessibility().permission(),
            keyTap: FakeVolumeKeyTap(),
            // Every device at 25%, unmuted.
            deviceVolume: { target in
                guard case .device(let uid) = target else { return FakeDeviceVolume(target: target, current: nil) }
                return FakeDeviceVolume(target: target, current: DeviceVolume(deviceUID: uid, deviceName: uid,
                                                                             volume: 0.25, muted: false))
            },
            // Every input at 50%, unmuted; the default input is never really changed.
            inputVolume: { uid in
                FakeDeviceVolume(target: .device(uid: uid),
                                 current: DeviceVolume(deviceUID: uid, deviceName: uid, volume: 0.5, muted: false))
            },
            writeDefaultInput: { [inputWrites] id in inputWrites.ids.append(id) }
        )
        model.start(requestPermission: false, permissionPollInterval: nil)
        let uid = try AudioObjectID.readDefaultOutputDevice().readDeviceUID()
        speakers = try #require(model.devices.device(withUID: uid))
    }

    private var watcher: FakeDeviceVolume {
        get throws { try #require(model.deviceVolumes[speakers.uid] as? FakeDeviceVolume) }
    }

    @Test func sliderSetsTheDevicesOwnLevel() throws {
        try model.setDeviceVolume(0.6, uid: speakers.uid)
        #expect(model.deviceLevel(uid: speakers.uid)?.volume == 0.6)
        #expect(try watcher.log == ["volume 0.6"])  // not muted: no unmute sent
    }

    /// As macOS's own slider: moving a muted device's level unmutes it.
    @Test func sliderUnmutesAMutedDevice() throws {
        try model.toggleDeviceMute(uid: speakers.uid)
        #expect(model.deviceLevel(uid: speakers.uid)?.muted == true)
        try model.setDeviceVolume(0.4, uid: speakers.uid)
        #expect(model.deviceLevel(uid: speakers.uid) == DeviceVolume(deviceUID: speakers.uid, deviceName: speakers.uid,
                                                                     volume: 0.4, muted: false))
        #expect(try watcher.log == ["mute", "volume 0.4", "unmute"])
    }

    @Test func muteButtonToggles() throws {
        try model.toggleDeviceMute(uid: speakers.uid)
        try model.toggleDeviceMute(uid: speakers.uid)
        #expect(try watcher.log == ["mute", "unmute"])
        #expect(model.deviceLevel(uid: speakers.uid)?.volume == 0.25)  // mute leaves the level alone
    }

    @Test func outOfRangeLevelsAreClamped() throws {
        try model.setDeviceVolume(1.2, uid: speakers.uid)
        try model.setDeviceVolume(-0.1, uid: speakers.uid)
        #expect(try watcher.log == ["volume 1.0", "volume 0.0"])
    }

    // MARK: A routed app's level on one device

    private let music = "com.apple.Music"
    private var output: Rule.Output { .device(uid: speakers.uid) }

    private func savedRule() throws -> Rule? {
        RulesStore(fileURL: model.store.fileURL).rules[music]  // what's on disk, read fresh
    }

    /// Dragging changes the level in memory (the Router plays it), and only letting go writes settings.json.
    @Test func appSliderPlaysAtOnceAndSavesOnRelease() throws {
        try model.store.upsert(Rule(bundleID: music, deviceUID: speakers.uid, volume: 0.8))
        try model.setDestinationVolume(0.5, bundleID: music, output: output)
        try model.setDestinationVolume(0.3, bundleID: music, output: output)
        #expect(model.store.rules[music]?.destination(for: output)?.volume == 0.3)
        #expect(try savedRule()?.volume == 0.8)  // not written while dragging

        try model.saveDestinationVolume()  // the drag ends
        #expect(try savedRule()?.volume == 0.3)
    }

    /// Like the device slider: moving a muted app's level unmutes it there. Only that device's level changes.
    @Test func appSliderUnmutesThatDestinationOnly() throws {
        var rule = Rule(bundleID: music, output: .systemDefault, volume: 0.7)
        rule.set(Rule.Destination(output: output, volume: 0.4, muted: true))
        try model.store.upsert(rule)
        try model.setDestinationVolume(0.6, bundleID: music, output: output)
        let updated = try #require(model.store.rules[music])
        #expect(updated.destination(for: output) == Rule.Destination(output: output, volume: 0.6, muted: false))
        #expect(updated.destination(for: .systemDefault) == Rule.Destination(output: .systemDefault, volume: 0.7))
    }

    @Test func appMuteButtonTogglesAndSaves() throws {
        try model.store.upsert(Rule(bundleID: music, deviceUID: speakers.uid, volume: 0.5))
        try model.toggleDestinationMute(bundleID: music, output: output)
        #expect(try savedRule()?.destination(for: output) == Rule.Destination(output: output, volume: 0.5, muted: true))
        try model.toggleDestinationMute(bundleID: music, output: output)
        #expect(try savedRule()?.muted == false)
    }

    /// Removed from Raycast while the panel was open: refused, nothing created.
    @Test func appControlsRefuseAGoneRuleOrDevice() throws {
        #expect(throws: RuleChangeError.self) { try model.setDestinationVolume(0.5, bundleID: music, output: output) }
        try model.store.upsert(Rule(bundleID: music, deviceUID: speakers.uid))
        #expect(throws: RuleChangeError.self) { try model.toggleDestinationMute(bundleID: music, output: .systemDefault) }
        #expect(model.store.rules[music]?.destinations.count == 1)
    }

    // MARK: Device checklist

    /// Checking a device adds it at full volume and saves; unchecking removes it, the others play on.
    @Test func checklistAddsAndRemovesDevices() throws {
        try model.store.upsert(Rule(bundleID: music, output: .systemDefault, volume: 0.5))
        try model.toggleDestination(bundleID: music, output: output)
        #expect(try savedRule()?.destinations == [Rule.Destination(output: .systemDefault, volume: 0.5),
                                                 Rule.Destination(output: output)])
        try model.toggleDestination(bundleID: music, output: .systemDefault)
        #expect(try savedRule()?.destinations == [Rule.Destination(output: output)])
    }

    /// Unchecking the last device stops routing the app, as Stop Routing does.
    @Test func uncheckingTheLastDeviceRemovesTheRule() throws {
        try model.store.upsert(Rule(bundleID: music, deviceUID: speakers.uid))
        try model.toggleDestination(bundleID: music, output: output)
        #expect(model.store.rules[music] == nil)
        #expect(try savedRule() == nil)
    }

    @Test func stopRoutingRemovesTheRule() throws {
        try model.store.upsert(Rule(bundleID: music, deviceUID: speakers.uid))
        try model.removeRule(bundleID: music)
        #expect(try savedRule() == nil)
        try model.removeRule(bundleID: music)  // already gone: nothing to do, no error
    }

    /// A device that isn't connected can't be added (it would wait forever), and a gone rule can't be changed.
    @Test func checklistRefusals() throws {
        #expect(throws: RuleChangeError.ruleNotFound(music)) {
            try model.toggleDestination(bundleID: music, output: output)
        }
        try model.store.upsert(Rule(bundleID: music, deviceUID: speakers.uid))
        #expect(throws: RuleChangeError.deviceNotFound("Unplugged:1")) {
            try model.toggleDestination(bundleID: music, output: .device(uid: "Unplugged:1"))
        }
        #expect(model.store.rules[music]?.destinations.count == 1)
    }

    // MARK: Volume keys

    @Test func volumeKeysCanControlADeviceAndGoBack() throws {
        try model.setActiveAudioDevice(uid: speakers.uid)
        #expect(model.store.activeAudioDevice == ActiveAudioDevice(deviceUID: speakers.uid, deviceName: speakers.name))
        #expect(RulesStore(fileURL: model.store.fileURL).activeAudioDevice?.deviceUID == speakers.uid)  // saved

        try model.resetActiveAudioDevice()
        #expect(model.store.activeAudioDevice == nil)
        #expect(model.volumeKeys == .off)
        try model.resetActiveAudioDevice()  // nothing set: nothing to do, no error
    }

    @Test func volumeKeysRefuseAnUnpluggedDevice() {
        #expect(throws: VolumeKeysChangeError.deviceNotFound("Unplugged:1")) {
            try model.setActiveAudioDevice(uid: "Unplugged:1")
        }
        #expect(model.store.activeAudioDevice == nil)
    }

    /// System default first (checked while nothing's set), connected devices default-first, hidden ones only in use,
    /// and the set device while unplugged.
    @Test func volumeKeysChoices() {
        func device(_ uid: String) -> AudioDevice {
            AudioDevice(uid: uid, objectID: 1, name: uid.capitalized, transport: .usb, outputChannels: 2)
        }
        let devices = [device("earpods"), device("lg"), device("speakers")]
        let hidden: Set = ["lg"]
        func choices(_ active: ActiveAudioDevice?) -> [StatusMenu.VolumeKeysChoice] {
            StatusMenu.volumeKeysChoices(active: active, devices: devices, defaultOutputUID: "speakers",
                                         isHidden: { hidden.contains($0) })
        }
        #expect(choices(nil) == [
            .init(deviceUID: nil, title: "System Default (Speakers)", isChecked: true),
            .init(deviceUID: "speakers", title: "Speakers", isChecked: false),
            .init(deviceUID: "earpods", title: "Earpods", isChecked: false),
        ])
        #expect(choices(ActiveAudioDevice(deviceUID: "lg", deviceName: "LG")).map(\.isChecked) == [false, false, false, true])
        #expect(choices(ActiveAudioDevice(deviceUID: "gone", deviceName: "WH-1000XM6")).last
                == .init(deviceUID: "gone", title: "WH-1000XM6 (not connected)", isChecked: true))
    }

    // MARK: Route an App

    /// A new rule: the picked device at full volume, saved.
    @Test func routingANewAppMakesARule() throws {
        try model.routeApp(bundleID: music, output: output, adding: true)
        #expect(try savedRule()?.destinations == [Rule.Destination(output: output)])
    }

    /// An app that has a rule already (any spelling) gets the device added, its other devices kept.
    @Test func routingARoutedAppAddsTheDevice() throws {
        try model.store.upsert(Rule(bundleID: music, output: .systemDefault, volume: 0.5))
        try model.routeApp(bundleID: "COM.apple.music", output: output, adding: true)
        #expect(try savedRule()?.destinations == [Rule.Destination(output: .systemDefault, volume: 0.5),
                                                 Rule.Destination(output: output)])
    }

    @Test func routingToAnUnpluggedDeviceIsRefused() throws {
        #expect(throws: RuleChangeError.deviceNotFound("Unplugged:1")) {
            try model.routeApp(bundleID: music, output: .device(uid: "Unplugged:1"), adding: true)
        }
        #expect(model.store.rules.isEmpty)
    }

    /// Not routed yet: nothing checked, nothing unplugged to list.
    @Test func choicesForAnAppWithoutARule() {
        let speakers = AudioDevice(uid: "speakers", objectID: 1, name: "Speakers", transport: .builtIn, outputChannels: 2)
        let choices = StatusMenu.deviceChoices(for: nil, devices: [speakers], defaultOutputUID: "speakers",
                                               isHidden: { _ in false })
        #expect(choices == [.init(output: .systemDefault, title: "System Default (Speakers)", isChecked: false),
                            .init(output: .device(uid: "speakers"), title: "Speakers", isChecked: false)])
    }

    /// System default first, then connected devices (the default first); hidden ones only when in use; a destination
    /// that isn't connected at the end, checked, so it can be removed.
    @Test func checklistLists() {
        func device(_ uid: String) -> AudioDevice {
            AudioDevice(uid: uid, objectID: 1, name: uid.capitalized, transport: .usb, outputChannels: 2)
        }
        let devices = [device("earpods"), device("lg"), device("speakers"), device("tv")]
        var rule = Rule(bundleID: music, deviceUID: "tv")
        rule.set(Rule.Destination(output: .device(uid: "gone")))
        let hidden: Set = ["lg", "speakers", "tv"]  // speakers: the default; tv: in use

        let choices = StatusMenu.deviceChoices(for: rule, devices: devices, defaultOutputUID: "speakers",
                                               isHidden: { hidden.contains($0) })
        #expect(choices == [
            .init(output: .systemDefault, title: "System Default (Speakers)", isChecked: false),
            .init(output: .device(uid: "speakers"), title: "Speakers", isChecked: false),
            .init(output: .device(uid: "earpods"), title: "Earpods", isChecked: false),
            .init(output: .device(uid: "tv"), title: "Tv", isChecked: true),
            .init(output: .device(uid: "gone"), title: "gone (not connected)", isChecked: true),
        ])
    }

    @Test func refusals() throws {
        #expect(throws: DeviceVolumeError.self) { try model.setDeviceVolume(0.5, uid: "Unplugged:1") }
        #expect(throws: DeviceVolumeError.self) { try model.toggleDeviceMute(uid: "Unplugged:1") }

        try watcher.current?.muted = nil  // a device that can't mute
        #expect(throws: DeviceVolumeError.unsupported("\(speakers.uid) can't mute")) {
            try model.toggleDeviceMute(uid: speakers.uid)
        }
        #expect(try watcher.log.isEmpty)
    }

    // MARK: - Hiding devices

    @Test func hideAndShowADevice() throws {
        try model.setDeviceHidden(true, uid: speakers.uid)
        #expect(model.store.hiddenDevices == [HiddenDevice(deviceUID: speakers.uid, deviceName: speakers.name)])
        try model.setDeviceHidden(true, uid: speakers.uid)  // again: no duplicate
        #expect(model.store.hiddenDevices.count == 1)
        try model.setDeviceHidden(false, uid: speakers.uid)
        #expect(model.store.hiddenDevices.isEmpty)
        try model.setDeviceHidden(false, uid: speakers.uid)  // not hidden: nothing to do, no error
    }

    // MARK: - Device icons and names

    /// Picking an icon remembers the device's name with it; Automatic removes the icon, and the name stays remembered.
    @Test func pickAndResetADevicesIcon() throws {
        try model.setDeviceIcon(.headphones, uid: speakers.uid)
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: speakers.uid, deviceName: speakers.name,
                                                              icon: "headphones")])
        #expect(model.store.icon(forDeviceUID: speakers.uid) == .headphones)
        try model.setDeviceIcon(nil, uid: speakers.uid)
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: speakers.uid, deviceName: speakers.name)])
    }

    /// The device list carries the name, sorted by it, with macOS's kept in `systemName`.
    @Test func renamedDeviceIsListedUnderItsName() throws {
        try model.setDeviceName("  AAAA Desk ", uid: speakers.uid)
        let renamed = try #require(model.devices.device(withUID: speakers.uid))
        #expect(renamed.name == "AAAA Desk")
        #expect(renamed.systemName == speakers.systemName)
        #expect(model.devices.devices.first?.uid == speakers.uid)  // sorted by the name shown
        #expect(model.devices.systemDevices.first { $0.uid == speakers.uid }?.name == speakers.systemName)
    }

    /// Whoever observes `devices` (the panel, the event stream) hears about a rename, though it's the store that
    /// changed: the getter reads the store, so observation tracks it too.
    @Test func renamingNotifiesDeviceListObservers() throws {
        final class Flag: @unchecked Sendable { var fired = false }
        let flag = Flag()
        withObservationTracking { _ = model.devices.devices } onChange: { flag.fired = true }
        try model.setDeviceName("Desk", uid: speakers.uid)
        #expect(flag.fired)
    }

    /// Renaming saves the name next to macOS's; nil goes back to macOS's name, which stays remembered.
    @Test func renameAndResetADevice() throws {
        try model.setDeviceName("Desk", uid: speakers.uid)
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: speakers.uid, deviceName: speakers.name,
                                                              name: "Desk")])
        try model.setDeviceName(nil, uid: speakers.uid)
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: speakers.uid, deviceName: speakers.name)])
    }

    // MARK: - Inputs (phase 12)

    /// A connected input to test with (the default one), and its fake watcher. nil on a Mac without any input.
    private func mic() throws -> (device: AudioDevice, watcher: FakeDeviceVolume)? {
        guard let uid = model.devices.defaultInputUID ?? model.devices.systemInputDevices.first?.uid else { return nil }
        let device = try #require(model.devices.inputDevice(withUID: uid))
        return (device, try #require(model.inputVolumes[uid] as? FakeDeviceVolume))
    }

    /// Every connected input gets its own watcher, the input side (separate from an output's).
    @Test func everyInputHasItsOwnWatcher() throws {
        #expect(Set(model.inputVolumes.keys) == Set(model.devices.systemInputDevices.map(\.uid)))
        guard let (device, _) = try mic() else { return }
        #expect(model.inputLevel(uid: device.uid)?.volume == 0.5)
    }

    /// Turning a muted mic up keeps it muted: unmuting is always its own step.
    @Test func inputSliderNeverUnmutes() throws {
        guard let (device, watcher) = try mic() else { return }
        try model.setInputMuted(true, uid: device.uid)
        try model.setInputVolume(0.3, uid: device.uid)
        #expect(model.inputLevel(uid: device.uid) == DeviceVolume(deviceUID: device.uid, deviceName: device.uid,
                                                                  volume: 0.3, muted: true))
        #expect(watcher.log == ["mute", "volume 0.3"])
    }

    @Test func inputMuteToggles() throws {
        guard let (device, watcher) = try mic() else { return }
        try model.toggleInputMute(uid: device.uid)
        try model.toggleInputMute(uid: device.uid)
        #expect(watcher.log == ["mute", "unmute"])
    }

    @Test func inputRefusals() throws {
        #expect(throws: DeviceVolumeError.self) { try model.setInputVolume(0.5, uid: "Unplugged:1") }
        #expect(throws: DeviceVolumeError.self) { try model.toggleInputMute(uid: "Unplugged:1") }
        guard let (device, watcher) = try mic() else { return }
        watcher.current?.muted = nil  // a mic without mute
        #expect(throws: DeviceVolumeError.unsupported("\(device.uid) can't mute")) {
            try model.toggleInputMute(uid: device.uid)
        }
        #expect(watcher.log.isEmpty)
    }

    /// Use as Input goes to the writer (a recorder here) with the device's current ID; an unknown UID writes nothing.
    @Test func setDefaultInputWritesTheDevice() throws {
        guard let (device, _) = try mic() else { return }
        try model.setDefaultInput(uid: device.uid)
        #expect(inputWrites.ids == [try #require(try AudioObjectID.deviceID(forUID: device.uid))])
        #expect(throws: DefaultInputError.notConnected("Unplugged:1")) { try model.setDefaultInput(uid: "Unplugged:1") }
        #expect(inputWrites.ids.count == 1)
    }

    /// Hiding an input remembers its macOS name, and leaves its output side (and the hidden outputs) alone.
    @Test func hideAndShowAnInput() throws {
        guard let (device, _) = try mic() else { return }
        try model.setInputHidden(true, uid: device.uid)
        try model.setInputHidden(true, uid: device.uid)  // again: no duplicate
        #expect(model.store.hiddenInputs == [HiddenDevice(deviceUID: device.uid, deviceName: device.systemName)])
        #expect(model.store.hiddenDevices.isEmpty)
        #expect(!model.store.isHidden(deviceUID: device.uid))
        try model.setInputHidden(false, uid: device.uid)
        #expect(model.store.hiddenInputs.isEmpty)
    }

    /// The 🎙 checklist: the default input first and checked; a hidden input only while it's the default.
    @Test func inputChoices() {
        func mic(_ uid: String) -> AudioDevice {
            AudioDevice(uid: uid, objectID: 1, name: uid.capitalized, transport: .usb, outputChannels: 0, inputChannels: 1)
        }
        let devices = [mic("earpods"), mic("macbook"), mic("zoom")]
        let hidden: Set = ["zoom"]
        func choices(_ defaultUID: String?) -> [InputDevicesSection.InputChoice] {
            InputDevicesSection.inputChoices(devices: devices, defaultInputUID: defaultUID,
                                             isHidden: { hidden.contains($0) })
        }
        #expect(choices("macbook") == [
            .init(deviceUID: "macbook", title: "Macbook", isChecked: true),
            .init(deviceUID: "earpods", title: "Earpods", isChecked: false),
        ])
        #expect(choices("zoom").first == .init(deviceUID: "zoom", title: "Zoom", isChecked: true))  // hidden, in use
        #expect(choices(nil).map(\.isChecked) == [false, false])
    }

    /// An unplugged device can be hidden too; it has no name to remember.
    @Test func hideAnUnpluggedDevice() throws {
        try model.setDeviceHidden(true, uid: "Unplugged:1")
        #expect(model.store.hiddenDevices == [HiddenDevice(deviceUID: "Unplugged:1", deviceName: nil)])
    }

    @Test func visibilityChoices() {
        func device(_ uid: String) -> AudioDevice {
            AudioDevice(uid: uid, objectID: 1, name: uid.capitalized, transport: .usb, outputChannels: 2)
        }
        let choices = StatusMenu.visibilityChoices(
            devices: [device("earpods"), device("lg"), device("speakers")],
            defaultOutputUID: "speakers",
            hidden: [HiddenDevice(deviceUID: "lg", deviceName: "LG"), HiddenDevice(deviceUID: "tv", deviceName: "TV"),
                     HiddenDevice(deviceUID: "dac", deviceName: "Schiit Modi")],
            unpluggedName: { $0 == "dac" ? "Desk" : nil }
        )
        #expect(choices == [
            .init(deviceUID: "speakers", title: "Speakers", isShown: true),  // the default first
            .init(deviceUID: "earpods", title: "Earpods", isShown: true),
            .init(deviceUID: "lg", title: "Lg", isShown: false),            // connected: its current name
            .init(deviceUID: "tv", title: "TV (not connected)", isShown: false),
            .init(deviceUID: "dac", title: "Desk (not connected)", isShown: false),  // the user's name wins
        ])
    }
}
