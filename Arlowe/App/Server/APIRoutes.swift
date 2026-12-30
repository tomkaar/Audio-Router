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
        // Rows are walked in declaration order; a path matches at most one row. Each closure captures `self`,
        // so handlers stay as methods and the table is a thin wiring layer. Throwing an `APIError` from a
        // handler lets `Route.dispatch` convert to the (status, code, message) that `APIRoutesTests` pins.
        let routes: [Route] = [
            Route("/v1/state", get: { _, _ in
                try Self.respond(json: self.stateForAPI())
            }),
            Route("/v1/events", get: { _, _ in
                .eventStream(self.stateEvents.subscribe())
            }),

            Route("/v1/system-volume", put: { req, _ in
                try self.putSystemVolume(body: req.body)
            }),
            Route("/v1/devices/{uid}/volume", put: { req, cap in
                try self.putDeviceVolume(uid: cap("uid"), body: req.body)
            }),
            Route("/v1/devices/{uid}/name",
                  put: { req, cap in try self.putDeviceName(uid: cap("uid"), body: req.body) },
                  delete: { _, cap in try self.deleteDeviceName(uid: cap("uid")) }),

            Route("/v1/default-output", put: { req, _ in
                try self.putDefaultOutput(body: req.body)
            }),
            Route("/v1/default-input", put: { req, _ in
                try self.putDefaultInput(body: req.body)
            }),
            Route("/v1/input-devices/{uid}/volume", put: { req, cap in
                try self.putInputVolume(uid: cap("uid"), body: req.body)
            }),
            Route("/v1/hidden-inputs/{uid}",
                  put: { _, cap in try self.hideInput(uid: cap("uid")) },
                  delete: { _, cap in try self.showInput(uid: cap("uid")) }),

            Route("/v1/browsers/{id}/{resource}", any: { req, cap in
                self.handleBrowserAPI(req, id: cap("id"), resource: cap("resource"))
            }),

            Route("/v1/settings", put: { req, _ in
                try self.putSettings(body: req.body)
            }),
            Route("/v1/active-device",
                  put: { req, _ in try self.putActiveAudioDevice(body: req.body) },
                  delete: { _, _ in try self.deleteActiveAudioDevice() }),

            Route("/v1/hidden-devices/{uid}",
                  put: { _, cap in try self.hideDevice(uid: cap("uid")) },
                  delete: { _, cap in try self.showDevice(uid: cap("uid")) }),

            Route("/v1/rules/{bundleID}",
                  put: { req, cap in try self.putRule(bundleID: cap("bundleID"), body: req.body) },
                  delete: { _, cap in try self.deleteRule(bundleID: cap("bundleID")) }),
            Route("/v1/rules/{bundleID}/destinations/{device}",
                  put: { req, cap in
                      try self.putDestination(bundleID: cap("bundleID"), device: cap("device"), body: req.body)
                  },
                  delete: { _, cap in
                      try self.deleteDestination(bundleID: cap("bundleID"), device: cap("device"))
                  }),
        ]
        return Route.dispatch(request, routes: routes)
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

    // MARK: - Handlers

    // PUT /v1/system-volume: sets volume/mute on the default output.
    private func putSystemVolume(body: Data) throws(APIError) -> HTTPResponse {
        let put = try Self.decodeVolumeBody(body)
        try Self.apply(put, to: systemVolume, noDevice: .noDefaultOutput)
        guard let current = systemVolumeForAPI() else { throw .noDefaultOutput }
        return try Self.respond(json: current)
    }

    // PUT /v1/devices/{uid}/volume: same for any connected output, through its own watcher.
    private func putDeviceVolume(uid: String, body: Data) throws(APIError) -> HTTPResponse {
        let put = try Self.decodeVolumeBody(body)
        guard let device = devices.device(withUID: uid), let watcher = deviceVolumes[uid] else {
            throw .deviceNotFound(uid: uid, kind: .output)
        }
        try Self.apply(put, to: watcher, noDevice: .deviceNotFound(uid: uid, kind: .output))
        return try Self.respond(json: deviceForAPI(device))
    }

    // PUT /v1/input-devices/{uid}/volume: input gain and mute (setting gain never unmutes).
    private func putInputVolume(uid: String, body: Data) throws(APIError) -> HTTPResponse {
        let put = try Self.decodeVolumeBody(body)
        guard let device = devices.inputDevice(withUID: uid), let watcher = inputVolumes[uid] else {
            throw .deviceNotFound(uid: uid, kind: .input)
        }
        try Self.apply(put, to: watcher, noDevice: .deviceNotFound(uid: uid, kind: .input))
        return try Self.respond(json: inputDeviceForAPI(device))
    }

    // PUT /v1/default-output: UID in body, 400 for anything missing (vs 404 for path routes).
    private func putDefaultOutput(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutDefaultOutput = try Self.decodeBody(body, example: #"{"deviceUID": "…"}"#)
        guard !put.deviceUID.isEmpty else { throw .invalidBodyShape(expected: #"{"deviceUID": "…"}"#) }
        do {
            try setDefaultOutput(uid: put.deviceUID)
        } catch {
            throw APIError.from(error)
        }
        guard let device = devices.device(withUID: put.deviceUID) else {
            throw .deviceInBodyNotConnected(uid: put.deviceUID, kind: .output)
        }
        return try Self.respond(json: deviceForAPI(device))
    }

    // PUT /v1/default-input: mirror of /v1/default-output for the input side.
    private func putDefaultInput(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutDefaultInput = try Self.decodeBody(body, example: #"{"deviceUID": "…"}"#)
        guard !put.deviceUID.isEmpty else { throw .invalidBodyShape(expected: #"{"deviceUID": "…"}"#) }
        do {
            try setDefaultInput(uid: put.deviceUID)
        } catch {
            throw APIError.from(error)
        }
        guard let input = devices.inputDevice(withUID: put.deviceUID) else {
            throw .deviceInBodyNotConnected(uid: put.deviceUID, kind: .input)
        }
        return try Self.respond(json: inputDeviceForAPI(input))
    }

    // PUT /v1/active-device: only a connected device can be picked, like a rule's device.
    private func putActiveAudioDevice(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutActiveAudioDevice = try Self.decodeBody(body, example: #"{"deviceUID": "…"}"#)
        guard !put.deviceUID.isEmpty else { throw .invalidBodyShape(expected: #"{"deviceUID": "…"}"#) }
        do {
            try setActiveAudioDevice(uid: put.deviceUID)
        } catch {
            throw APIError.from(error)
        }
        guard let active = activeAudioDeviceForAPI() else { throw .savedButMissing(what: "active audio device") }
        return try Self.respond(json: active)
    }

    // DELETE /v1/active-device: 204 whether or not one was set.
    private func deleteActiveAudioDevice() throws(APIError) -> HTTPResponse {
        do {
            try resetActiveAudioDevice()
        } catch {
            throw APIError.from(error)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/settings: changes what's given, keeps the rest.
    private func putSettings(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutSettings = try Self.decodeBody(body, example:
            #"{"showVolumeHUD": false}, {"volumeHUDPosition": "topLeft"} (topLeft, topMiddle, topRight), or {"mcp": {"enabled": true, "observe": true, "adjust": false, "route": false}}"#)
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
            throw .settingsSaveFailed(error)
        }
        return try Self.respond(json: settingsForAPI())
    }

    private func settingsForAPI() -> API.Settings {
        API.Settings(showVolumeHUD: store.settings.showVolumeHUD,
                     volumeHUDPosition: store.settings.volumeHUDPosition,
                     mcp: store.settings.mcp)
    }

    // PUT /v1/devices/{uid}/name — connected only. Blank or macOS's name goes back to macOS's.
    private func putDeviceName(uid: String, body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutDeviceName = try Self.decodeBody(body, example: #"{"name": "Desk Speakers"}"#)
        guard put.name.count <= Self.maxDeviceNameLength else {
            throw .invalidName(maxLength: Self.maxDeviceNameLength)
        }
        guard devices.anyDevice(withUID: uid) != nil else {
            throw .deviceNotFound(uid: uid, kind: .any)
        }
        do {
            try setDeviceName(put.name, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        // Answered as an output if it is one (as before inputs), else as the input it is.
        if let output = devices.device(withUID: uid) {
            return try Self.respond(json: deviceForAPI(output))
        }
        guard let input = devices.inputDevice(withUID: uid) else {
            throw .deviceNotFound(uid: uid, kind: .any)
        }
        return try Self.respond(json: inputDeviceForAPI(input))
    }

    // DELETE /v1/devices/{uid}/name — any UID, connected or not; 204 whether or not it was renamed.
    private func deleteDeviceName(uid: String) throws(APIError) -> HTTPResponse {
        do {
            try setDeviceName(nil, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/hidden-inputs/{uid}: any UID, connected or not.
    private func hideInput(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try setInputHidden(true, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        guard let hidden = store.hiddenInputs.first(where: { $0.deviceUID == uid }) else {
            throw .savedButMissing(what: "hidden input")
        }
        return try Self.respond(json: hiddenInputForAPI(hidden))
    }

    // DELETE /v1/hidden-inputs/{uid}: 204 whether or not it was hidden.
    private func showInput(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try setInputHidden(false, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/hidden-devices/{uid}: any UID, connected or not; connected name remembered so unplugged lookup works.
    private func hideDevice(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try setDeviceHidden(true, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        guard let hidden = store.hiddenDevices.first(where: { $0.deviceUID == uid }) else {
            throw .savedButMissing(what: "hidden device")
        }
        return try Self.respond(json: hiddenDeviceForAPI(hidden))
    }

    // DELETE /v1/hidden-devices/{uid}: 204 whether or not it was hidden.
    private func showDevice(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try setDeviceHidden(false, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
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

    // PUT /v1/rules/{bundleId}: upsert. Fields left out keep their current value.
    private func putRule(bundleID: String, body: Data) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        let put: API.PutRule = try Self.decodeBody(body,
            example: #"{"deviceUID": "…", "appName": "…", "volume": 0.5}"#)
        if put.deviceUID != nil && put.followsSystemDefault == true {
            throw .invalidBody(message: "Give deviceUID or followsSystemDefault, not both")
        }
        if put.deviceUID == nil && put.followsSystemDefault == false {
            throw .invalidBody(message: "followsSystemDefault: false needs a deviceUID (the device to use instead)")
        }
        if let uid = put.deviceUID {
            guard !uid.isEmpty else {
                throw .invalidBody(message: "deviceUID must not be empty")
            }
            // Route only to what's connected: a typo'd UID would otherwise sit at "device-missing" forever.
            guard devices.device(withUID: uid) != nil else {
                throw .deviceInBodyNotConnected(uid: uid, kind: .output)
            }
        }
        if let volume = put.volume, !(0...1).contains(volume) {
            throw .invalidVolume(got: volume)
        }

        // Bundle IDs are case-insensitive: update an existing rule whatever its spelling. Learned helpers are always
        // kept; so is the volume unless given (moving Music to other headphones shouldn't reset how loud it is).
        let key = existingRuleKey(for: bundleID) ?? bundleID
        let existing = store.rules[key]
        let requested: Rule.Output? = if let uid = put.deviceUID { .device(uid: uid) }
                                      else if put.followsSystemDefault == true { .systemDefault }
                                      else { nil }
        guard let output = requested ?? existing?.output else {
            throw .invalidBody(message: "A new rule needs deviceUID or followsSystemDefault: true")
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
            throw .settingsSaveFailed(error)
        }
        // Reconcile now, so the response carries the rule's real status (the observation-triggered reconcile comes
        // a moment later and then finds nothing to do).
        reconcileNow()
        return try Self.respond(json: ruleForAPI(rule))
    }

    // DELETE /v1/rules/{bundleId}: 204 whether or not a rule existed.
    private func deleteRule(bundleID: String) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        do {
            try removeRule(bundleID: bundleID)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/rules/{bundleId}/destinations/{device}: also plays the app on `output`, or changes its level there.
    private func putDestination(bundleID: String, device: String, body: Data) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        guard !device.isEmpty else {
            throw .invalidDevice(message: #"Give a device UID, or "default""#)
        }
        let output: Rule.Output = device == "default" ? .systemDefault : .device(uid: device)

        // An empty body means "no changes": add the device at full volume, or leave it as it is.
        let put: API.PutDestination
        if body.isEmpty {
            put = API.PutDestination(volume: nil, muted: nil)
        } else {
            put = try Self.decodeBody(body, example: #"{"volume": 0.5, "muted": false}"#)
        }
        if let volume = put.volume, !(0...1).contains(volume) {
            throw .invalidVolume(got: volume)
        }
        let rule: Rule
        do {
            rule = try setDestination(bundleID: bundleID, output: output, volume: put.volume, muted: put.muted)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return try Self.respond(json: ruleForAPI(rule))
    }

    // DELETE /v1/rules/{bundleId}/destinations/{device}: 204 always; removing the last destination removes the rule.
    private func deleteDestination(bundleID: String, device: String) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        guard !device.isEmpty else {
            throw .invalidDevice(message: #"Give a device UID, or "default""#)
        }
        let output: Rule.Output = device == "default" ? .systemDefault : .device(uid: device)
        do {
            try removeDestination(bundleID: bundleID, output: output)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return HTTPResponse(status: .noContent)
    }

    // MARK: - Shared helpers

    /// Decode a JSON body or throw `invalidBodyShape`. The `example` shows a valid body; the translator prepends
    /// "Expected a JSON body like " so the handler just names the shape.
    private static func decodeBody<T: Decodable>(_ body: Data, example: String) throws(APIError) -> T {
        do {
            return try JSONDecoder().decode(T.self, from: body)
        } catch {
            throw .invalidBodyShape(expected: example)
        }
    }

    /// Decode a `PutVolume` body and check the volume is in 0…1. Shared by the three volume routes.
    private static func decodeVolumeBody(_ body: Data) throws(APIError) -> API.PutVolume {
        let put: API.PutVolume = try decodeBody(body, example: #"{"volume": 0.5, "muted": false}"#)
        if let volume = put.volume, !(0...1).contains(volume) {
            throw .invalidVolume(got: volume)
        }
        return put
    }

    /// Set what's given on `control`: volume first, then mute. A mute failure after a volume change still leaves
    /// the volume changed; both stay independent. `noDevice` says which `APIError` the caller wants for the
    /// `DeviceVolumeError.noDevice` case — 400 `.noDefaultOutput` for /v1/system-volume, 404 `.deviceNotFound`
    /// for the path-targeted routes.
    private static func apply(_ put: API.PutVolume, to control: any DeviceVolumeControl,
                              noDevice: APIError) throws(APIError) {
        do throws(DeviceVolumeError) {
            if let volume = put.volume { try control.setVolume(volume) }
            if let muted = put.muted { try control.setMuted(muted) }
        } catch {
            throw APIError.from(error, noDevice: noDevice)
        }
    }

    /// Encode `value` as JSON; wrap a JSON encoder failure as `.encodingFailed`.
    private static func respond(json value: some Encodable) throws(APIError) -> HTTPResponse {
        do {
            return try .json(value)
        } catch {
            throw .encodingFailed(String(describing: error))
        }
    }

    // MARK: - Shared validation

    /// Reverse-DNS style: letters, digits, '.', '-', '_'. Also keeps '/' and spaces out of settings.json keys.
    static func isValidBundleID(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && bundleID.count <= 255
            && bundleID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    /// Longer names are refused: they'd only be cut off in every list.
    static let maxDeviceNameLength = 100
}
