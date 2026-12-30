import Foundation
import Testing
@testable import Arlowe

/// What the fake TCC preflight returns: 0 = granted, 1 = denied.
@MainActor final class PreflightValue {
    var value: Int32? = 0
}

/// AppModel with fake monitors, a temporary rules file and the FakeBackend: these tests check the *wiring*, that a
/// change to an input leads to a reconcile. The Router's decisions are covered in RouterTests.
@MainActor
struct AppModelTests {
    let backend = FakeBackend()
    let preflight = PreflightValue()
    let monitor = FakeDeviceMonitor()
    let processes = FakeProcessMonitor()
    let model: AppModel
    let speakersUID = FakeDeviceMonitor.speakers.uid  // the default output

    init() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AppModelTests-\(UUID().uuidString)")
        let preflight = preflight
        model = AppModel(
            permission: AudioCapturePermission(preflight: { preflight.value }),
            store: RulesStore(fileURL: folder.appending(path: "settings.json")),
            devices: monitor,
            processes: processes,
            backend: backend,
            accessibility: FakeAccessibility().permission(),
            keyTap: FakeVolumeKeyTap()  // never the real keyboard
        )
    }

    /// A fixed pause, only for "nothing more should happen" checks (positive checks use `waitUntil`).
    private func settle(_ milliseconds: Int = 50) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func rule(_ bundleID: String) -> Rule {
        Rule(bundleID: bundleID, deviceUID: speakersUID)
    }

    @Test func inputsReflectTheLiveObjects() throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        try model.store.upsert(rule("com.example.b"))
        try model.store.upsert(rule("com.example.a"))

        let inputs = model.inputs
        #expect(inputs.permission == .granted)
        #expect(inputs.rules.map(\.bundleID) == ["com.example.a", "com.example.b"])
        #expect(inputs.deviceUIDs == [speakersUID, FakeDeviceMonitor.earpods.uid])
        #expect(inputs.defaultOutputUID == speakersUID)
    }

    // MARK: Devices and apps coming and going

    /// Unplugged: the app plays untapped. Back: the route starts again.
    @Test func aRouteFollowsItsDevicesConnection() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { backend.running.count == 1 })

        monitor.outputs.removeAll { $0.uid == speakersUID }
        #expect(await waitUntil { backend.running.isEmpty })
        #expect(model.router.statuses["com.example.test"] == .deviceMissing)

        monitor.outputs.append(FakeDeviceMonitor.speakers)
        #expect(await waitUntil { backend.running.map(\.outputUID) == [speakersUID] })
    }

    @Test func aRuleOnTheDefaultMovesWithIt() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        try model.store.upsert(Rule(bundleID: "com.example.test", output: .systemDefault))
        #expect(await waitUntil { backend.running.map(\.outputUID) == [speakersUID] })

        try model.setDefaultOutput(uid: FakeDeviceMonitor.earpods.uid)
        #expect(await waitUntil { backend.running.map(\.outputUID) == [FakeDeviceMonitor.earpods.uid] })
    }

    /// The app launches and plays: its rule turns active and its own helper is learned.
    @Test func aRuledAppStartingIsNoticed() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { model.router.statuses["com.example.test"] == .waitingForApp })

        let identity = AppIdentity(bundleID: "com.example.test", name: "Example")
        processes.apps = AudioApp.group(["com.example.test", "com.example.test.helper"].enumerated().map { index, bundleID in
            AudioProcess(objectID: UInt32(index + 100), pid: pid_t(index + 100), bundleID: bundleID, processName: nil,
                         isPlaying: true, app: identity)
        })
        #expect(await waitUntil { model.router.statuses["com.example.test"] == .active })
        #expect(model.store.rules["com.example.test"]?.helperBundleIDs == ["com.example.test.helper"])
        #expect(model.arloweSignals.isPlaying)
    }

    @Test func theMonitorsRunWithTheModel() {
        #expect(!monitor.isRunning && !processes.isRunning)
        model.start(requestPermission: false, permissionPollInterval: nil)
        #expect(monitor.isRunning && processes.isRunning)
        model.stop()
        #expect(!monitor.isRunning && !processes.isRunning)
    }

    // MARK: When it reconciles

    @Test func savingARuleStartsItsRouteAndRemovingStopsIt() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        #expect(backend.started.isEmpty)

        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { backend.running.count == 1 })
        #expect(backend.running.map(\.target) == [.bundleIDs(["com.example.test"])])
        #expect(model.router.statuses["com.example.test"] == .waitingForApp)

        try model.store.remove(bundleID: "com.example.test")
        #expect(await waitUntil { backend.running.isEmpty })
    }

    @Test func aBurstOfChangesCoalesces() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        let before = model.reconcileCount

        // Three saves in one main-actor turn: `onChange` fires on the first, the reconcile sees all three.
        for name in ["a", "b", "c"] { try model.store.upsert(rule("com.example.\(name)")) }
        #expect(await waitUntil { backend.started.count == 3 })
        try await settle()                               // room for any (wrong) extra reconciles to show up

        #expect(backend.started.count == 3)              // each route started exactly once
        #expect(model.reconcileCount - before == 1)
    }

    @Test func revokedPermissionStopsEverything() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { backend.running.count == 1 })

        preflight.value = 1
        model.permission.refresh()
        #expect(await waitUntil { backend.running.isEmpty })
        #expect(model.router.statuses["com.example.test"] == .noPermission)
    }

    @Test func pollingNoticesAPermissionChange() async throws {
        model.start(requestPermission: false, permissionPollInterval: .milliseconds(20))
        defer { model.stop() }
        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { backend.running.count == 1 })

        preflight.value = 1          // flipped in System Settings: no notification, only the poll sees it
        #expect(await waitUntil { model.router.statuses["com.example.test"] == .noPermission })
    }

    @Test func pollingAnUnchangedPermissionDoesNotReconcile() async throws {
        model.start(requestPermission: false, permissionPollInterval: .milliseconds(10))
        defer { model.stop() }
        let before = model.reconcileCount
        try await settle(200)        // ~20 polls
        #expect(model.reconcileCount == before)
    }

    @Test func stopTearsDownAndStopsReacting() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { backend.running.count == 1 })

        model.stop()
        #expect(backend.running.isEmpty)
        try model.store.upsert(rule("com.example.other"))
        try await settle()
        #expect(backend.started.count == 1)
    }

    // MARK: Remembered device names

    /// macOS's name of each connected device the rules play on: once per device, by app then destination order;
    /// unplugged devices and the system default left out; the user's own name never.
    @Test func ruledDeviceNamesAreMacOSNamesOfConnectedDevices() {
        func device(_ uid: String) -> AudioDevice {
            AudioDevice(uid: uid, objectID: 1, name: uid.capitalized, transport: .usb, outputChannels: 2)
        }
        let rules = [
            Rule(bundleID: "com.b", deviceUID: "speakers", extraDestinations: [.init(output: .device(uid: "earpods"))]),
            Rule(bundleID: "com.a", output: .systemDefault,
                 extraDestinations: [.init(output: .device(uid: "unplugged")), .init(output: .device(uid: "speakers"))]),
        ]
        let names = AppModel.ruledDeviceNames(rules: rules, devices: [device("earpods"), device("speakers").named("Desk")])
        #expect(names.map(\.deviceUID) == ["speakers", "earpods"])
        #expect(names.map(\.deviceName) == ["Speakers", "Earpods"])
    }

    /// A rule saved while running gets its device's name remembered, and it stays after the rule is gone.
    @Test func savingARuleRemembersItsDevicesName() async throws {
        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        let systemName = try #require(model.devices.device(withUID: speakersUID)?.systemName)
        #expect(model.store.rememberedName(forDeviceUID: speakersUID) == nil)

        try model.store.upsert(rule("com.example.test"))
        #expect(await waitUntil { model.store.rememberedName(forDeviceUID: speakersUID) == systemName })

        try model.store.remove(bundleID: "com.example.test")
        try await settle()
        #expect(model.store.deviceSettings == [DeviceSettings(deviceUID: speakersUID, deviceName: systemName)])
    }

    /// Rules saved before this existed: their connected devices' names are filled in at launch.
    @Test func launchRemembersTheNamesOfExistingRulesDevices() throws {
        try model.store.upsert(rule("com.example.test"))
        #expect(model.store.deviceSettings.isEmpty)

        model.start(requestPermission: false, permissionPollInterval: nil)
        defer { model.stop() }
        #expect(model.store.rememberedName(forDeviceUID: speakersUID) == model.devices.device(withUID: speakersUID)?.systemName)
    }
}

@MainActor
struct AudioCapturePermissionRefreshTests {
    @Test func refreshOnlyAssignsOnChange() {
        let preflight = PreflightValue()
        let permission = AudioCapturePermission(preflight: { preflight.value })
        #expect(permission.status == .granted)

        // Count observation notifications: each one would be a reconcile in the app.
        let notifications = NotificationCount()
        withObservationTracking { _ = permission.status } onChange: { notifications.increment() }
        permission.refresh()                 // same value
        #expect(notifications.value == 0)

        preflight.value = 1
        permission.refresh()                 // changed
        #expect(notifications.value == 1)
        #expect(permission.status == .denied)
    }
}

/// `onChange` is a `@Sendable` closure, so it can't mutate a captured local; it gets a lock-protected counter instead.
private final class NotificationCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
