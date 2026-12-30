import Foundation

/// The external view of `AppModel`: convert internal state to the API types the clients see (Raycast, the
/// Chrome extension's host, the `arlowe` CLI, `arlowe mcp` tools). Every field on `API.State` is produced
/// here, so a wire-shape change lives in one file; `APIRoutes.swift` only dispatches and calls into these.
///
/// Projections are read-only `AppModel` methods — they take no parameters they don't get from the model, so
/// each call compiles its answer from `self.devices`, `self.store`, `self.router`, etc. in one pass.
extension AppModel {
    /// The state as compact JSON, for the event stream: the same encoding as `GET /v1/state`'s body.
    func encodedStateForAPI() -> Data {
        (try? HTTPResponse.json(stateForAPI()).body) ?? Data("{}".utf8)
    }

    func stateForAPI() -> API.State {
        API.State(
            version: ArloweApp.version,
            permission: permission.status.rawValue,
            devices: devices.devices.map(deviceForAPI),
            apps: processes.apps.map { API.App(bundleId: $0.bundleID, name: $0.name, isPlaying: $0.isPlaying) },
            rules: store.rules.values
                .map(ruleForAPI)
                .sorted { ($0.appName ?? $0.bundleId).lowercased() < ($1.appName ?? $1.bundleId).lowercased() },
            systemVolume: systemVolumeForAPI(),
            activeAudioDevice: activeAudioDeviceForAPI(),
            hiddenDevices: store.hiddenDevices.map(hiddenDeviceForAPI),
            settings: settingsForAPI(),
            inputDevices: devices.inputDevices.map(inputDeviceForAPI),
            hiddenInputs: store.hiddenInputs.map(hiddenInputForAPI),
            browserSessions: browserSessionsForAPI()
        )
    }

    func deviceForAPI(_ device: AudioDevice) -> API.Device {
        let level = deviceLevel(uid: device.uid)
        return API.Device(uid: device.uid, name: device.name, systemName: device.systemName,
                          transport: device.transport.apiCode,
                          isDefault: device.uid == devices.defaultOutputUID,
                          volume: level?.volume, muted: level?.muted,
                          isHidden: store.isHidden(deviceUID: device.uid))
    }

    /// An input, the input side of a device: its gain and mute, whether it's the default input, hidden as an input.
    func inputDeviceForAPI(_ device: AudioDevice) -> API.Device {
        let level = inputLevel(uid: device.uid)
        return API.Device(uid: device.uid, name: device.name, systemName: device.systemName,
                          transport: device.transport.apiCode,
                          isDefault: device.uid == devices.defaultInputUID,
                          volume: level?.volume, muted: level?.muted,
                          isHidden: store.isInputHidden(deviceUID: device.uid))
    }

    func hiddenInputForAPI(_ hidden: HiddenDevice) -> API.HiddenDevice {
        API.HiddenDevice(deviceUID: hidden.deviceUID,
                         deviceName: deviceName(uid: hidden.deviceUID, remembered: hidden.deviceName),
                         isConnected: devices.inputDevice(withUID: hidden.deviceUID) != nil)
    }

    func hiddenDeviceForAPI(_ hidden: HiddenDevice) -> API.HiddenDevice {
        let connected = devices.device(withUID: hidden.deviceUID)
        return API.HiddenDevice(deviceUID: hidden.deviceUID,
                                deviceName: deviceName(uid: hidden.deviceUID, remembered: hidden.deviceName),
                                isConnected: connected != nil)
    }

    func activeAudioDeviceForAPI() -> API.ActiveAudioDevice? {
        guard let active = store.activeAudioDevice else { return nil }
        let connected = devices.device(withUID: active.deviceUID)
        // Only if it's about this device: right after a change, the volume control may still follow the previous one.
        let level = activeDeviceVolume.current.flatMap { $0.deviceUID == active.deviceUID ? $0 : nil }
        return API.ActiveAudioDevice(deviceUID: active.deviceUID,
                                     deviceName: deviceName(uid: active.deviceUID, remembered: active.deviceName),
                                     isConnected: connected != nil, volume: level?.volume, muted: level?.muted,
                                     volumeKeys: volumeKeys.rawValue)
    }

    func systemVolumeForAPI() -> API.SystemVolume? {
        systemVolume.current.map(named).map {
            API.SystemVolume(deviceUID: $0.deviceUID, deviceName: $0.deviceName, volume: $0.volume, muted: $0.muted)
        }
    }

    func settingsForAPI() -> API.Settings {
        API.Settings(showVolumeHUD: store.settings.showVolumeHUD,
                     volumeHUDPosition: store.settings.volumeHUDPosition,
                     mcp: store.settings.mcp)
    }

    func ruleForAPI(_ rule: Rule) -> API.Rule {
        let status = router.statuses[rule.bundleID]
        let statuses = router.destinationStatuses[rule.bundleID] ?? [:]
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
            appName: rule.appName ?? processes.app(withBundleID: rule.bundleID)?.name,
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
        case .device(let uid): deviceName(uid: uid)
        case .systemDefault: devices.defaultOutputUID.flatMap { devices.device(withUID: $0)?.name }
        }
    }

    static func errorMessage(_ status: RuleStatus?) -> String? {
        if case .error(let message) = status { message } else { nil }
    }

    func browserSessionsForAPI() -> [API.BrowserSession] {
        browsers.connected.flatMap { browser in
            browser.sessions.map { session in
                API.BrowserSession(
                    browserId: browser.id, browserBundleId: browser.bundleID, browserName: browser.name,
                    tabId: session.tabID, title: session.title, artist: session.artist, album: session.album,
                    artwork: session.artwork.map { API.Artwork(src: $0.src, sizes: $0.sizes) },
                    state: session.state.rawValue, position: session.position, duration: session.duration,
                    readAt: session.positionDate.map { ($0.timeIntervalSince1970 * 1000).rounded() },
                    isLive: session.isLive, muted: session.muted, canPrevious: session.canPrevious,
                    canNext: session.canNext, canSeek: session.canSeek, url: session.url)
            }
        }
    }
}
