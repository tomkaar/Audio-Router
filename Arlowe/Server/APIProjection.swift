import ArloweContracts
import ArloweCore
import Foundation

/// The external view of `AppModel`: convert internal state to the API types the clients see (Raycast, the
/// `arlowe` CLI, `arlowe mcp` tools). Every field on `API.State` is produced here, so a wire-shape change
/// lives in one file; `APIRoutes.swift` only dispatches and calls into these.
///
/// Projections only read: each call compiles its answer from `model.devices`, `model.store`, `model.router`, etc. in
/// one pass.
extension APIServer {
    /// The state as compact JSON, for the event stream: the same encoding as `GET /v1/state`'s body.
    func encodedStateForAPI() -> Data {
        (try? HTTPResponse.json(stateForAPI()).body) ?? Data("{}".utf8)
    }

    func stateForAPI() -> API.State {
        API.State(
            version: AppEnvironment.version,
            permission: model.permission.status.rawValue,
            devices: model.devices.devices.map(deviceForAPI),
            apps: model.processes.apps.map { API.App(bundleId: $0.bundleID, name: $0.name, isPlaying: $0.isPlaying) },
            rules: model.store.rules.values
                .map(ruleForAPI)
                .sorted { ($0.appName ?? $0.bundleId).lowercased() < ($1.appName ?? $1.bundleId).lowercased() },
            systemVolume: systemVolumeForAPI(),
            activeAudioDevice: activeAudioDeviceForAPI(),
            hiddenDevices: model.store.hiddenDevices.map(hiddenDeviceForAPI),
            settings: settingsForAPI(),
            inputDevices: model.devices.inputDevices.map(inputDeviceForAPI),
            hiddenInputs: model.store.hiddenInputs.map(hiddenInputForAPI)
        )
    }

    func deviceForAPI(_ device: AudioDevice) -> API.Device {
        let level = model.deviceLevel(uid: device.uid)
        return API.Device(uid: device.uid, name: device.name, systemName: device.systemName,
                          transport: device.transport.apiCode,
                          isDefault: device.uid == model.devices.defaultOutputUID,
                          volume: level?.volume, muted: level?.muted,
                          isHidden: model.store.isHidden(deviceUID: device.uid))
    }

    /// An input, the input side of a device: its gain and mute, whether it's the default input, hidden as an input.
    func inputDeviceForAPI(_ device: AudioDevice) -> API.Device {
        let level = model.inputLevel(uid: device.uid)
        return API.Device(uid: device.uid, name: device.name, systemName: device.systemName,
                          transport: device.transport.apiCode,
                          isDefault: device.uid == model.devices.defaultInputUID,
                          volume: level?.volume, muted: level?.muted,
                          isHidden: model.store.isInputHidden(deviceUID: device.uid))
    }

    func hiddenInputForAPI(_ hidden: HiddenDevice) -> API.HiddenDevice {
        API.HiddenDevice(deviceUID: hidden.deviceUID,
                         deviceName: model.deviceName(uid: hidden.deviceUID, remembered: hidden.deviceName),
                         isConnected: model.devices.inputDevice(withUID: hidden.deviceUID) != nil)
    }

    func hiddenDeviceForAPI(_ hidden: HiddenDevice) -> API.HiddenDevice {
        let connected = model.devices.device(withUID: hidden.deviceUID)
        return API.HiddenDevice(deviceUID: hidden.deviceUID,
                                deviceName: model.deviceName(uid: hidden.deviceUID, remembered: hidden.deviceName),
                                isConnected: connected != nil)
    }

    func activeAudioDeviceForAPI() -> API.ActiveAudioDevice? {
        guard let active = model.store.activeAudioDevice else { return nil }
        let connected = model.devices.device(withUID: active.deviceUID)
        // Only if it's about this device: right after a change, the volume control may still follow the previous one.
        let level = model.activeDeviceVolume.current.flatMap { $0.deviceUID == active.deviceUID ? $0 : nil }
        return API.ActiveAudioDevice(deviceUID: active.deviceUID,
                                     deviceName: model.deviceName(uid: active.deviceUID, remembered: active.deviceName),
                                     isConnected: connected != nil, volume: level?.volume, muted: level?.muted,
                                     volumeKeys: model.volumeKeys.rawValue)
    }

    func systemVolumeForAPI() -> API.SystemVolume? {
        model.systemVolume.current.map(model.named).map {
            API.SystemVolume(deviceUID: $0.deviceUID, deviceName: $0.deviceName, volume: $0.volume, muted: $0.muted)
        }
    }

    func settingsForAPI() -> API.Settings {
        API.Settings(showVolumeHUD: model.store.settings.showVolumeHUD,
                     volumeHUDPosition: model.store.settings.volumeHUDPosition,
                     mcp: model.store.settings.mcp)
    }

    func ruleForAPI(_ rule: Rule) -> API.Rule {
        let status = model.router.statuses[rule.bundleID]
        let statuses = model.router.destinationStatuses[rule.bundleID] ?? [:]
        let destinations = rule.destinations.map { destination in
            let status = statuses[destination.output]
            return API.Destination(
                deviceUID: destination.output.deviceUID,
                followsSystemDefault: destination.output == .systemDefault,
                deviceName: currentDeviceName(for: destination.output),
                volume: destination.volume,
                muted: destination.muted,
                status: status?.code ?? "pending",
                error: Self.errorMessage(status)
            )
        }
        return API.Rule(
            bundleId: rule.bundleID,
            appName: rule.appName ?? model.processes.app(withBundleID: rule.bundleID)?.name,
            deviceUID: rule.deviceUID,
            followsSystemDefault: rule.output == .systemDefault,
            deviceName: currentDeviceName(for: rule.output),
            volume: rule.volume,
            muted: rule.muted,
            status: status?.code ?? "pending",   // "pending": saved, not reconciled yet (only before start)
            error: Self.errorMessage(status),
            destinations: destinations
        )
    }

    /// The device an output plays on, by name. A fixed device: its name, also while it's unplugged (the remembered
    /// one, so Raycast can say which device is missing). The default: the current default, absent if there's none.
    func currentDeviceName(for output: Rule.Output) -> String? {
        switch output {
        case .device(let uid): model.deviceName(uid: uid)
        case .systemDefault: model.devices.defaultOutputUID.flatMap { model.devices.device(withUID: $0)?.name }
        }
    }

    static func errorMessage(_ status: RuleStatus?) -> String? {
        if case .error(let message) = status { message } else { nil }
    }
}
