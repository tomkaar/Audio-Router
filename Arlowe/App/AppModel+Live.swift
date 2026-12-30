import ArloweAudio
import ArloweCore

extension AppModel {
    /// The model on the real Mac: CoreAudio, the system's permissions, the keyboard. `AppModel` itself knows only the
    /// protocols; this is where they get their real versions. Tests use fakes (`AppModel.fake`).
    static func live(store: RulesStore) -> AppModel {
        AppModel(
            permission: AudioCapturePermission(),
            store: store,
            devices: CoreAudioDeviceMonitor(),
            processes: CoreAudioProcessMonitor(),
            backend: CoreAudioBackend(),
            systemVolume: CoreAudioDeviceVolume(target: .systemDefault),
            activeDeviceVolume: CoreAudioDeviceVolume(target: nil),
            accessibility: AccessibilityPermission(),
            keyTap: CGEventVolumeKeyTap(),
            hud: VolumeHUDController(),
            deviceVolume: { CoreAudioDeviceVolume(target: $0) },
            inputVolume: { CoreAudioDeviceVolume(target: .device(uid: $0), scope: .input) }
        )
    }
}
