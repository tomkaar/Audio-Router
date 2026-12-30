import ArloweContracts
import Foundation

// Small builders for API values, with defaults for everything a test doesn't care about.

extension API.State {
    static func fixture(
        version: String = "0.5.0", permission: String = "granted", devices: [API.Device] = [],
        apps: [API.App] = [], rules: [API.Rule] = [], systemVolume: API.SystemVolume? = nil,
        activeAudioDevice: API.ActiveAudioDevice? = nil, inputDevices: [API.Device] = [],
        hiddenDevices: [API.HiddenDevice] = [], hiddenInputs: [API.HiddenDevice] = [],
        settings: API.Settings = API.Settings(showVolumeHUD: true, volumeHUDPosition: .topRight)
    ) -> API.State {
        API.State(
            version: version, permission: permission, devices: devices, apps: apps, rules: rules,
            systemVolume: systemVolume, activeAudioDevice: activeAudioDevice, hiddenDevices: hiddenDevices,
            settings: settings, inputDevices: inputDevices, hiddenInputs: hiddenInputs
        )
    }
}

extension API.Device {
    static func fixture(_ name: String, uid: String? = nil, systemName: String? = nil, transport: String = "usb",
                        isDefault: Bool = false, volume: Double? = 0.5, muted: Bool? = false,
                        isHidden: Bool = false) -> API.Device {
        API.Device(uid: uid ?? name, name: name, systemName: systemName ?? name, transport: transport,
                   isDefault: isDefault, volume: volume, muted: muted, isHidden: isHidden)
    }
}

extension API.HiddenDevice {
    static func fixture(_ name: String?, uid: String, connected: Bool = false) -> API.HiddenDevice {
        API.HiddenDevice(deviceUID: uid, deviceName: name, isConnected: connected)
    }
}

extension API.Destination {
    static func fixture(_ deviceName: String?, uid: String? = nil, followsDefault: Bool = false, volume: Double = 1,
                        muted: Bool = false, status: String = "active", error: String? = nil) -> API.Destination {
        API.Destination(deviceUID: followsDefault ? nil : (uid ?? deviceName), followsSystemDefault: followsDefault,
                        deviceName: deviceName, volume: volume, muted: muted, status: status, error: error)
    }
}

extension API.Rule {
    static func fixture(_ bundleId: String, appName: String? = nil, destinations: [API.Destination],
                        status: String = "active") -> API.Rule {
        let main = destinations[0]
        return API.Rule(bundleId: bundleId, appName: appName, deviceUID: main.deviceUID,
                        followsSystemDefault: main.followsSystemDefault, deviceName: main.deviceName,
                        volume: main.volume, muted: main.muted, status: status, error: nil,
                        destinations: destinations)
    }
}

extension API.App {
    static func fixture(_ name: String, _ bundleId: String, playing: Bool = false) -> API.App {
        API.App(bundleId: bundleId, name: name, isPlaying: playing)
    }
}
