import Foundation

/// The API's routes, on the model they read and change. The socket server calls `handleAPI` on the main actor, so
/// routes touch AppModel directly, no locking.
///
///   GET    /v1/state               everything Raycast shows
///   PUT    /v1/rules/{bundleId}    route an app or change its rule:
///                                  body {"deviceUID"? | "followsSystemDefault"?, "appName"?, "volume"?, "muted"?}
///   DELETE /v1/rules/{bundleId}    stop routing it (the app follows the system default again)
///   PUT    /v1/rules/{bundleId}/destinations/{deviceUID | default}
///                                  also play the app on that device, or change its level there: body {"volume"?, "muted"?}
///   DELETE /v1/rules/{bundleId}/destinations/{deviceUID | default}
///                                  stop playing it there (the last one removes the rule)
///   PUT    /v1/system-volume       the default output's own volume/mute: body {"volume"?, "muted"?}
///   PUT    /v1/devices/{deviceUID}/volume
///                                  any connected output's own volume/mute: body {"volume"?, "muted"?}
///   PUT    /v1/default-output      make a connected output the default output: body {"deviceUID"}
///   PUT    /v1/active-device       the device the volume keys control: body {"deviceUID"}
///   DELETE /v1/active-device       back to normal: the keys control the default output
///   PUT    /v1/hidden-devices/{deviceUID}
///                                  leave that device out of the pickers (no body)
///   DELETE /v1/hidden-devices/{deviceUID}
///                                  show it again
///   PUT    /v1/settings            the helper's preferences: body {"showVolumeHUD"?, "volumeHUDPosition"?}
///   GET    /v1/events              Server-Sent Events: `state` (the /v1/state JSON) on connect and on every change
///   GET/PUT/POST /v1/browsers/{id}/… the browser extension's host: see BrowserRoutes.swift
extension AppModel {
    func handleAPI(_ request: HTTPRequest) -> HTTPResponse {
        let segments = request.pathSegments
        switch segments {
        case ["v1", "state"]:
            guard request.method == "GET" else { return .methodNotAllowed(allow: ["GET"]) }
            return Self.respond(json: stateForAPI())

        case ["v1", "events"]:
            guard request.method == "GET" else { return .methodNotAllowed(allow: ["GET"]) }
            return .eventStream(stateEvents.subscribe())

        case ["v1", "system-volume"]:
            guard request.method == "PUT" else { return .methodNotAllowed(allow: ["PUT"]) }
            return putSystemVolume(body: request.body)

        case _ where segments.count == 4 && segments[0] == "v1" && segments[1] == "devices" && segments[3] == "volume":
            guard request.method == "PUT" else { return .methodNotAllowed(allow: ["PUT"]) }
            // Percent-decoded like a destination's device, so the client encodes the UID (encodeURIComponent).
            return putDeviceVolume(uid: segments[2], body: request.body)

        case _ where segments.count == 4 && segments[0] == "v1" && segments[1] == "devices" && segments[3] == "name":
            switch request.method {  // the UID percent-decoded, as for the volume
            case "PUT": return putDeviceName(uid: segments[2], body: request.body)
            case "DELETE": return deleteDeviceName(uid: segments[2])
            default: return .methodNotAllowed(allow: ["PUT", "DELETE"])
            }

        case ["v1", "default-output"]:
            guard request.method == "PUT" else { return .methodNotAllowed(allow: ["PUT"]) }
            return putDefaultOutput(body: request.body)

        case ["v1", "default-input"]:
            guard request.method == "PUT" else { return .methodNotAllowed(allow: ["PUT"]) }
            return putDefaultInput(body: request.body)

        case _ where segments.count == 4 && segments[0] == "v1" && segments[1] == "input-devices" && segments[3] == "volume":
            guard request.method == "PUT" else { return .methodNotAllowed(allow: ["PUT"]) }
            return putInputVolume(uid: segments[2], body: request.body)  // the UID percent-decoded, as for outputs

        case _ where segments.count == 3 && segments[0] == "v1" && segments[1] == "hidden-inputs":
            let uid = segments[2]
            guard !uid.isEmpty else {
                return .error(.badRequest, code: "invalid_device", message: "Give a device UID")
            }
            switch request.method {
            case "PUT": return hideInput(uid: uid)
            case "DELETE": return showInput(uid: uid)
            default: return .methodNotAllowed(allow: ["PUT", "DELETE"])
            }

        case _ where segments.count == 4 && segments[0] == "v1" && segments[1] == "browsers":
            return handleBrowserAPI(request, id: segments[2], resource: segments[3])  // BrowserRoutes.swift

        case ["v1", "settings"]:
            guard request.method == "PUT" else { return .methodNotAllowed(allow: ["PUT"]) }
            return putSettings(body: request.body)

        case ["v1", "active-device"]:
            switch request.method {
            case "PUT": return putActiveAudioDevice(body: request.body)
            case "DELETE": return deleteActiveAudioDevice()
            default: return .methodNotAllowed(allow: ["PUT", "DELETE"])
            }

        case _ where segments.count == 3 && segments[0] == "v1" && segments[1] == "hidden-devices":
            // Percent-decoded, like the other device paths: the client encodes the UID.
            let uid = segments[2]
            guard !uid.isEmpty else {
                return .error(.badRequest, code: "invalid_device", message: "Give a device UID")
            }
            switch request.method {
            case "PUT": return hideDevice(uid: uid)
            case "DELETE": return showDevice(uid: uid)
            default: return .methodNotAllowed(allow: ["PUT", "DELETE"])
            }

        case _ where segments.count == 3 && segments[0] == "v1" && segments[1] == "rules":
            let bundleID = segments[2]
            guard Self.isValidBundleID(bundleID) else {
                return .error(.badRequest, code: "invalid_bundle_id",
                              message: "\"\(bundleID)\" is not a bundle ID (letters, digits, '.', '-', '_')")
            }
            switch request.method {
            case "PUT": return putRule(bundleID: bundleID, body: request.body)
            case "DELETE": return deleteRule(bundleID: bundleID)
            default: return .methodNotAllowed(allow: ["PUT", "DELETE"])
            }

        case _ where segments.count == 5 && segments[0] == "v1" && segments[1] == "rules" && segments[3] == "destinations":
            let bundleID = segments[2]
            guard Self.isValidBundleID(bundleID) else {
                return .error(.badRequest, code: "invalid_bundle_id",
                              message: "\"\(bundleID)\" is not a bundle ID (letters, digits, '.', '-', '_')")
            }
            // Segments arrive percent-decoded, so a UID like "AppleUSBAudioEngine:Apple, Inc.:EarPods:…:1" works
            // as long as the client encodes it (encodeURIComponent).
            let device = segments[4]
            guard !device.isEmpty else {
                return .error(.badRequest, code: "invalid_device", message: "Give a device UID, or \"default\"")
            }
            let output: Rule.Output = device == "default" ? .systemDefault : .device(uid: device)
            switch request.method {
            case "PUT": return putDestination(bundleID: bundleID, output: output, body: request.body)
            case "DELETE": return deleteDestination(bundleID: bundleID, output: output)
            default: return .methodNotAllowed(allow: ["PUT", "DELETE"])
            }

        default:
            return .error(.notFound, code: "not_found", message: "No route for \(request.method) \(request.path)")
        }
    }

    // MARK: - GET /v1/state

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

    private func deviceForAPI(_ device: AudioDevice) -> API.Device {
        let level = deviceLevel(uid: device.uid)
        return API.Device(uid: device.uid, name: device.name, systemName: device.systemName,
                          transport: device.transport.apiCode,
                          isDefault: device.uid == devices.defaultOutputUID,
                          volume: level?.volume, muted: level?.muted,
                          isHidden: store.isHidden(deviceUID: device.uid))
    }

    /// An input, the input side of a device: its gain and mute, whether it's the default input, hidden as an input.
    private func inputDeviceForAPI(_ device: AudioDevice) -> API.Device {
        let level = inputLevel(uid: device.uid)
        return API.Device(uid: device.uid, name: device.name, systemName: device.systemName,
                          transport: device.transport.apiCode,
                          isDefault: device.uid == devices.defaultInputUID,
                          volume: level?.volume, muted: level?.muted,
                          isHidden: store.isInputHidden(deviceUID: device.uid))
    }

    private func hiddenInputForAPI(_ hidden: HiddenDevice) -> API.HiddenDevice {
        API.HiddenDevice(deviceUID: hidden.deviceUID,
                         deviceName: deviceName(uid: hidden.deviceUID, remembered: hidden.deviceName),
                         isConnected: devices.inputDevice(withUID: hidden.deviceUID) != nil)
    }

    private func hiddenDeviceForAPI(_ hidden: HiddenDevice) -> API.HiddenDevice {
        let connected = devices.device(withUID: hidden.deviceUID)
        return API.HiddenDevice(deviceUID: hidden.deviceUID,
                                deviceName: deviceName(uid: hidden.deviceUID, remembered: hidden.deviceName),
                                isConnected: connected != nil)
    }

    private func activeAudioDeviceForAPI() -> API.ActiveAudioDevice? {
        guard let active = store.activeAudioDevice else { return nil }
        let connected = devices.device(withUID: active.deviceUID)
        // Only if it's about this device: right after a change, the volume control may still follow the previous one.
        let level = activeDeviceVolume.current.flatMap { $0.deviceUID == active.deviceUID ? $0 : nil }
        return API.ActiveAudioDevice(deviceUID: active.deviceUID,
                                     deviceName: deviceName(uid: active.deviceUID, remembered: active.deviceName),
                                     isConnected: connected != nil, volume: level?.volume, muted: level?.muted,
                                     volumeKeys: volumeKeys.rawValue)
    }

    private func systemVolumeForAPI() -> API.SystemVolume? {
        systemVolume.current.map(named).map {
            API.SystemVolume(deviceUID: $0.deviceUID, deviceName: $0.deviceName, volume: $0.volume, muted: $0.muted)
        }
    }

    // MARK: - PUT /v1/system-volume

    /// Sets what's given (see `apply`) on the default output, and answers with its level.
    private func putSystemVolume(body: Data) -> HTTPResponse {
        let put: API.PutVolume
        switch Self.decodeVolume(body) {
        case .success(let decoded): put = decoded
        case .failure(let refusal): return refusal.response
        }
        if let error = Self.apply(put, to: systemVolume) {
            return Self.volumeError(error, noDevice: (.badRequest, "no_default_output"))
        }
        guard let current = systemVolumeForAPI() else {
            return .error(.badRequest, code: "no_default_output", message: "There's no default output device")
        }
        return Self.respond(json: current)
    }

    // MARK: - PUT /v1/devices/{deviceUID}/volume

    /// Like `PUT /v1/system-volume`, for any connected output: through the device's own watcher (the one that gives
    /// `devices[].volume`), so the answer and the next event show the new level. Answers with the device as `GET
    /// /v1/state` lists it.
    private func putDeviceVolume(uid: String, body: Data) -> HTTPResponse {
        let put: API.PutVolume
        switch Self.decodeVolume(body) {
        case .success(let decoded): put = decoded
        case .failure(let refusal): return refusal.response
        }
        // A watcher exists for every connected device; none means it isn't (or has only just been) plugged in.
        guard let device = devices.device(withUID: uid), let watcher = deviceVolumes[uid] else {
            return .error(.notFound, code: "device_not_found", message: "No connected output device with UID \(uid)")
        }
        if let error = Self.apply(put, to: watcher) {
            return Self.volumeError(error, noDevice: (.notFound, "device_not_found"))
        }
        return Self.respond(json: deviceForAPI(device))
    }

    // MARK: - PUT /v1/default-output

    /// Makes a connected output the default output. 400 `device_not_found` for anything else, as for the default input:
    /// the UID is in the body. Answers with the device as `devices[]` lists it.
    private func putDefaultOutput(body: Data) -> HTTPResponse {
        guard let put = try? JSONDecoder().decode(API.PutDefaultOutput.self, from: body), !put.deviceUID.isEmpty else {
            return .error(.badRequest, code: "invalid_body", message: #"Expected a JSON body like {"deviceUID": "…"}"#)
        }
        do {
            try setDefaultOutput(uid: put.deviceUID)
        } catch {
            switch error {
            case .notConnected: return .error(.badRequest, code: "device_not_found", message: error.description)
            case .failed: return .error(.internalServerError, code: "coreaudio_error", message: error.description)
            }
        }
        guard let device = devices.device(withUID: put.deviceUID) else {
            return .error(.badRequest, code: "device_not_found", message: "No connected output device with UID \(put.deviceUID)")
        }
        return Self.respond(json: deviceForAPI(device))
    }

    // MARK: Volume bodies, shared by both volume routes

    /// A refused body, as the response to send.
    private struct VolumeBodyError: Error { let response: HTTPResponse }

    /// The body, or the response refusing it: not JSON like {"volume"?, "muted"?}, or a volume outside 0…1.
    private static func decodeVolume(_ body: Data) -> Swift.Result<API.PutVolume, VolumeBodyError> {
        guard let put = try? JSONDecoder().decode(API.PutVolume.self, from: body) else {
            return .failure(VolumeBodyError(response: .error(.badRequest, code: "invalid_body",
                                   message: #"Expected a JSON body like {"volume": 0.5, "muted": false}"#)))
        }
        if let volume = put.volume, !(0...1).contains(volume) {
            return .failure(VolumeBodyError(response: .error(.badRequest, code: "invalid_volume",
                                   message: "volume must be between 0 and 1, got \(volume)")))
        }
        return .success(put)
    }

    /// Sets what's given: volume first, then mute. If the mute fails, the volume has still changed, and the error says
    /// what didn't happen. Volume and mute stay independent: the client decides whether a volume change also unmutes.
    private static func apply(_ put: API.PutVolume, to control: any DeviceVolumeControl) -> DeviceVolumeError? {
        do throws(DeviceVolumeError) {
            if let volume = put.volume { try control.setVolume(volume) }
            if let muted = put.muted { try control.setMuted(muted) }
            return nil
        } catch {
            return error
        }
    }

    /// `noDevice` differs per route: no default output at all, or a device that's gone.
    private static func volumeError(_ error: DeviceVolumeError, noDevice: (HTTPStatus, String)) -> HTTPResponse {
        let (status, code): (HTTPStatus, String) = switch error {
        case .noDevice: noDevice
        case .unsupported: (.badRequest, "volume_unsupported")
        case .failed: (.internalServerError, "coreaudio_error")
        }
        return .error(status, code: code, message: error.description)
    }

    // MARK: - PUT / DELETE /v1/active-device

    /// Only a connected device can be picked, like a rule's device: a typo'd UID would otherwise sit there doing
    /// nothing. Once set, it stays set through unplugging (the keys just go back to macOS until it returns).
    private func putActiveAudioDevice(body: Data) -> HTTPResponse {
        guard let put = try? JSONDecoder().decode(API.PutActiveAudioDevice.self, from: body), !put.deviceUID.isEmpty else {
            return .error(.badRequest, code: "invalid_body", message: #"Expected a JSON body like {"deviceUID": "…"}"#)
        }
        do {
            try setActiveAudioDevice(uid: put.deviceUID)  // applied at once: the response has its volume and status
        } catch {
            return Self.volumeKeysChangeError(error)
        }
        guard let active = activeAudioDeviceForAPI() else {
            return .error(.internalServerError, code: "save_failed", message: "The active audio device didn't stick")
        }
        return Self.respond(json: active)
    }

    /// 204 whether or not one was set, like deleting a rule: Reset never has to check first.
    private func deleteActiveAudioDevice() -> HTTPResponse {
        do {
            try resetActiveAudioDevice()  // the keys are macOS's again before the 204 goes out
        } catch {
            return Self.volumeKeysChangeError(error)
        }
        return HTTPResponse(status: .noContent)
    }

    private static func volumeKeysChangeError(_ error: VolumeKeysChangeError) -> HTTPResponse {
        switch error {
        case .deviceNotFound: .error(.badRequest, code: "device_not_found", message: error.description)
        case .saveFailed: .error(.internalServerError, code: "save_failed", message: error.description)
        }
    }

    // MARK: - PUT /v1/settings

    /// Changes what's given, keeps the rest. Answers with all the settings.
    private func putSettings(body: Data) -> HTTPResponse {
        guard let put = try? JSONDecoder().decode(API.PutSettings.self, from: body) else {
            return .error(.badRequest, code: "invalid_body",
                          message: #"Expected a JSON body like {"showVolumeHUD": false}, {"volumeHUDPosition": "topLeft"} (topLeft, topMiddle, topRight), or {"mcp": {"enabled": true, "observe": true, "adjust": false, "route": false}}"#)
        }
        var updated = store.settings
        if let show = put.showVolumeHUD { updated.showVolumeHUD = show }
        if let position = put.volumeHUDPosition { updated.volumeHUDPosition = position }
        if let mcp = put.mcp {
            if let enabled = mcp.enabled { updated.mcp.enabled = enabled }
            if let observe = mcp.observe { updated.mcp.observe = observe }
            if let adjust = mcp.adjust { updated.mcp.adjust = adjust }
            if let route = mcp.route { updated.mcp.route = route }
        }
        do {
            try store.setSettings(updated)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        return Self.respond(json: settingsForAPI())
    }

    private func settingsForAPI() -> API.Settings {
        API.Settings(showVolumeHUD: store.settings.showVolumeHUD,
                     volumeHUDPosition: store.settings.volumeHUDPosition,
                     mcp: store.settings.mcp)
    }

    // MARK: - PUT / DELETE /v1/devices/{deviceUID}/name

    /// Longer names are refused: they'd only be cut off in every list.
    static let maxDeviceNameLength = 100

    /// Renames a connected device (the panel's Rename…), and answers with it as `/v1/state` lists it. Blank, or
    /// macOS's own name, goes back to macOS's name (`RulesStore.setName`).
    private func putDeviceName(uid: String, body: Data) -> HTTPResponse {
        guard let put = try? JSONDecoder().decode(API.PutDeviceName.self, from: body) else {
            return .error(.badRequest, code: "invalid_body", message: #"Expected a JSON body like {"name": "Desk Speakers"}"#)
        }
        guard put.name.count <= Self.maxDeviceNameLength else {
            return .error(.badRequest, code: "invalid_name",
                          message: "A device name can be at most \(Self.maxDeviceNameLength) characters")
        }
        guard devices.anyDevice(withUID: uid) != nil else {
            return .error(.notFound, code: "device_not_found", message: "No connected audio device with UID \(uid)")
        }
        do {
            try setDeviceName(put.name, uid: uid)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        // Answered as an output if it is one (as before inputs), else as the input it is.
        if let output = devices.device(withUID: uid) { return Self.respond(json: deviceForAPI(output)) }
        guard let input = devices.inputDevice(withUID: uid) else {
            return .error(.notFound, code: "device_not_found", message: "No connected audio device with UID \(uid)")
        }
        return Self.respond(json: inputDeviceForAPI(input))
    }

    /// Back to macOS's name. Any UID, connected or not; 204 whether or not it was renamed, like the other DELETEs.
    private func deleteDeviceName(uid: String) -> HTTPResponse {
        do {
            try setDeviceName(nil, uid: uid)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        return HTTPResponse(status: .noContent)
    }

    // MARK: - Inputs (phase 12)

    /// Makes a connected input the default input. 400 `device_not_found` for anything else, like the active device:
    /// the UID is in the body. Answers with the input as `inputDevices[]` lists it.
    private func putDefaultInput(body: Data) -> HTTPResponse {
        guard let put = try? JSONDecoder().decode(API.PutDefaultInput.self, from: body), !put.deviceUID.isEmpty else {
            return .error(.badRequest, code: "invalid_body", message: #"Expected a JSON body like {"deviceUID": "…"}"#)
        }
        do {
            try setDefaultInput(uid: put.deviceUID)
        } catch {
            switch error {
            case .notConnected: return .error(.badRequest, code: "device_not_found", message: error.description)
            case .failed: return .error(.internalServerError, code: "coreaudio_error", message: error.description)
            }
        }
        guard let input = devices.inputDevice(withUID: put.deviceUID) else {
            return .error(.badRequest, code: "device_not_found", message: "No connected input device with UID \(put.deviceUID)")
        }
        return Self.respond(json: inputDeviceForAPI(input))
    }

    /// An input's own gain and/or mute, as `PUT /v1/devices/{uid}/volume` for outputs. Setting the gain never unmutes.
    private func putInputVolume(uid: String, body: Data) -> HTTPResponse {
        let put: API.PutVolume
        switch Self.decodeVolume(body) {
        case .success(let decoded): put = decoded
        case .failure(let refusal): return refusal.response
        }
        guard let device = devices.inputDevice(withUID: uid), let watcher = inputVolumes[uid] else {
            return .error(.notFound, code: "device_not_found", message: "No connected input device with UID \(uid)")
        }
        if let error = Self.apply(put, to: watcher) {
            return Self.volumeError(error, noDevice: (.notFound, "device_not_found"))
        }
        return Self.respond(json: inputDeviceForAPI(device))
    }

    /// Any UID, connected or not, like hiding an output.
    private func hideInput(uid: String) -> HTTPResponse {
        do {
            try setInputHidden(true, uid: uid)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        guard let hidden = store.hiddenInputs.first(where: { $0.deviceUID == uid }) else {
            return .error(.internalServerError, code: "save_failed", message: "The hidden input didn't stick")
        }
        return Self.respond(json: hiddenInputForAPI(hidden))
    }

    /// 204 whether or not it was hidden.
    private func showInput(uid: String) -> HTTPResponse {
        do {
            try setInputHidden(false, uid: uid)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        return HTTPResponse(status: .noContent)
    }

    // MARK: - PUT / DELETE /v1/hidden-devices/{deviceUID}

    /// Any UID can be hidden, connected or not (hiding is harmless: it only takes a device out of lists); a connected
    /// device's name is remembered so it can be shown again by name while unplugged. Answers with the hidden device.
    private func hideDevice(uid: String) -> HTTPResponse {
        do {
            try setDeviceHidden(true, uid: uid)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        guard let hidden = store.hiddenDevices.first(where: { $0.deviceUID == uid }) else {
            return .error(.internalServerError, code: "save_failed", message: "The hidden device didn't stick")
        }
        return Self.respond(json: hiddenDeviceForAPI(hidden))
    }

    /// 204 whether or not it was hidden, like the other DELETEs.
    private func showDevice(uid: String) -> HTTPResponse {
        do {
            try setDeviceHidden(false, uid: uid)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        return HTTPResponse(status: .noContent)
    }

    private func ruleForAPI(_ rule: Rule) -> API.Rule {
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
    private func currentDeviceName(for output: Rule.Output) -> String? {
        switch output {
        case .device(let uid): deviceName(uid: uid)
        case .systemDefault: devices.defaultOutputUID.flatMap { devices.device(withUID: $0)?.name }
        }
    }

    private static func errorMessage(_ status: RuleStatus?) -> String? {
        if case .error(let message) = status { message } else { nil }
    }

    // MARK: - PUT / DELETE /v1/rules/{bundleId}

    /// Creates a rule or changes an existing one. Fields left out of the body keep their current value, so
    /// `{"volume": 0.4}` changes only the volume: no device check, which also works while the rule's device is
    /// unplugged. Volume never restarts the route (see Router), so a running app just fades to the new level.
    private func putRule(bundleID: String, body: Data) -> HTTPResponse {
        let put: API.PutRule
        do {
            put = try JSONDecoder().decode(API.PutRule.self, from: body)
        } catch {
            return .error(.badRequest, code: "invalid_body",
                          message: #"Expected a JSON body like {"deviceUID": "…", "appName": "…", "volume": 0.5}"#)
        }
        if put.deviceUID != nil && put.followsSystemDefault == true {
            return .error(.badRequest, code: "invalid_body", message: "Give deviceUID or followsSystemDefault, not both")
        }
        if put.deviceUID == nil && put.followsSystemDefault == false {
            return .error(.badRequest, code: "invalid_body",
                          message: "followsSystemDefault: false needs a deviceUID (the device to use instead)")
        }
        if let uid = put.deviceUID {
            guard !uid.isEmpty else {
                return .error(.badRequest, code: "invalid_body", message: "deviceUID must not be empty")
            }
            // Route only to what's connected: a typo'd UID would otherwise sit at "device-missing" forever.
            guard devices.device(withUID: uid) != nil else {
                return .error(.badRequest, code: "device_not_found", message: "No connected output device with UID \(uid)")
            }
        }
        if let volume = put.volume, !(0...1).contains(volume) {
            return .error(.badRequest, code: "invalid_volume", message: "volume must be between 0 and 1, got \(volume)")
        }

        // Bundle IDs are case-insensitive: update an existing rule whatever its spelling. Learned helpers are always
        // kept; so is the volume unless given (moving Music to other headphones shouldn't reset how loud it is).
        let key = existingRuleKey(for: bundleID) ?? bundleID
        let existing = store.rules[key]
        let requested: Rule.Output? = if let uid = put.deviceUID { .device(uid: uid) }
                                      else if put.followsSystemDefault == true { .systemDefault }
                                      else { nil }
        guard let output = requested ?? existing?.output else {
            return .error(.badRequest, code: "invalid_body",
                          message: "A new rule needs deviceUID or followsSystemDefault: true")
        }
        // This endpoint sets the *main* destination. Extra destinations (phase 11) are kept as they are.
        let rule = Rule(
            bundleID: key,
            output: output,
            appName: put.appName ?? existing?.appName ?? processes.app(withBundleID: key)?.name,
            helperBundleIDs: existing?.helperBundleIDs ?? [],
            volume: put.volume ?? existing?.volume ?? 1,
            muted: put.muted ?? existing?.muted ?? false,
            extraDestinations: Array(existing?.extraDestinations ?? [])
        )
        do {
            try store.upsert(rule)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save settings.json: \(error.localizedDescription)")
        }
        // Reconcile now, so the response carries the rule's real status (the observation-triggered reconcile comes
        // a moment later and then finds nothing to do).
        reconcileNow()
        return Self.respond(json: ruleForAPI(rule))
    }

    private func deleteRule(bundleID: String) -> HTTPResponse {
        // 204 whether or not a rule existed: deleting is idempotent, so the client never has to check first.
        do {
            try removeRule(bundleID: bundleID)
        } catch {
            return Self.ruleChangeError(error, bundleID: bundleID)
        }
        return HTTPResponse(status: .noContent)
    }

    // MARK: - PUT / DELETE /v1/rules/{bundleId}/destinations/{device}

    /// Also plays the app on `output`, or changes its level there. Works on any destination, the main one included.
    /// The rule must exist: "also" needs something to add to (a new rule is made with `PUT /v1/rules/{bundleId}`).
    private func putDestination(bundleID: String, output: Rule.Output, body: Data) -> HTTPResponse {
        let put: API.PutDestination
        do {
            // An empty body means "no changes": add the device at full volume, or leave it as it is.
            put = body.isEmpty ? API.PutDestination(volume: nil, muted: nil)
                               : try JSONDecoder().decode(API.PutDestination.self, from: body)
        } catch {
            return .error(.badRequest, code: "invalid_body", message: #"Expected a JSON body like {"volume": 0.5, "muted": false}"#)
        }
        if let volume = put.volume, !(0...1).contains(volume) {
            return .error(.badRequest, code: "invalid_volume", message: "volume must be between 0 and 1, got \(volume)")
        }
        let rule: Rule
        do {
            rule = try setDestination(bundleID: bundleID, output: output, volume: put.volume, muted: put.muted)
        } catch {
            return Self.ruleChangeError(error, bundleID: bundleID)
        }
        return Self.respond(json: ruleForAPI(rule))
    }

    /// Stops playing the app on `output`; the others play on. Removing the last destination removes the rule (a rule
    /// without destinations is no rule). 204 in every case, like the other DELETEs: the client never checks first.
    private func deleteDestination(bundleID: String, output: Rule.Output) -> HTTPResponse {
        do {
            try removeDestination(bundleID: bundleID, output: output)
        } catch {
            return Self.ruleChangeError(error, bundleID: bundleID)
        }
        return HTTPResponse(status: .noContent)
    }

    // MARK: - Helpers

    /// A refused rule change (AppModel+Rules.swift) as its API error.
    private static func ruleChangeError(_ error: RuleChangeError, bundleID: String) -> HTTPResponse {
        switch error {
        case .ruleNotFound, .destinationNotFound:
            .error(.notFound, code: "rule_not_found",
                   message: "No rule for \(bundleID): route it first with PUT /v1/rules/\(bundleID)")
        case .deviceNotFound:
            .error(.badRequest, code: "device_not_found", message: error.description)
        case .saveFailed:
            .error(.internalServerError, code: "save_failed", message: error.description)
        }
    }

    /// Reverse-DNS style: letters, digits, '.', '-', '_'. Also keeps '/' and spaces out of settings.json keys.
    static func isValidBundleID(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && bundleID.count <= 255
            && bundleID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    private static func respond(json value: some Encodable) -> HTTPResponse {
        do {
            return try .json(value)
        } catch {
            return .error(.internalServerError, code: "encoding_failed", message: String(describing: error))
        }
    }
}

extension HTTPResponse {
    /// 405 with the `Allow` header HTTP requires: which methods this path does accept.
    static func methodNotAllowed(allow methods: [String]) -> HTTPResponse {
        var response = HTTPResponse.error(.methodNotAllowed, code: "method_not_allowed",
                                          message: "Allowed: \(methods.joined(separator: ", "))")
        response.headers.append(("Allow", methods.joined(separator: ", ")))
        return response
    }
}
