@testable import Arlowe
@testable import ArloweCore

extension AppModel {
    /// A model with nothing real in it: no device, app, key or settings file of this Mac is read or changed. Pass the
    /// parts the test looks at. Permission to record is granted, Accessibility isn't; every output device is at 25 % and
    /// every input at 50 %, unmuted.
    static func fake(
        permission: any AudioCapturePermissionChecking = AudioCapturePermission(preflight: { 0 }),
        storage: any SettingsStorage = FakeSettingsStorage(),
        devices: any DeviceMonitor = FakeDeviceMonitor(),
        processes: any ProcessMonitor = FakeProcessMonitor(),
        backend: any AudioBackend = FakeBackend(),
        systemVolume: any DeviceVolumeControl = FakeDeviceVolume(),
        activeDeviceVolume: any DeviceVolumeControl = FakeDeviceVolume(target: nil, current: nil),
        accessibility: any AccessibilityPermissionChecking = FakeAccessibility().permission(),
        keyTap: any VolumeKeyTapping = FakeVolumeKeyTap(),
        hud: any VolumeHUDPresenting = FakeVolumeHUD()
    ) -> AppModel {
        AppModel(
            permission: permission,
            store: RulesStore(storage: storage),
            devices: devices,
            processes: processes,
            backend: backend,
            systemVolume: systemVolume,
            activeDeviceVolume: activeDeviceVolume,
            accessibility: accessibility,
            keyTap: keyTap,
            hud: hud,
            deviceVolume: { target in
                guard case .device(let uid) = target else { return FakeDeviceVolume(target: target, current: nil) }
                return FakeDeviceVolume(target: target, current: DeviceVolume(deviceUID: uid, deviceName: uid,
                                                                             volume: 0.25, muted: false))
            },
            inputVolume: { uid in
                FakeDeviceVolume(target: .device(uid: uid),
                                 current: DeviceVolume(deviceUID: uid, deviceName: uid, volume: 0.5, muted: false))
            }
        )
    }
}
