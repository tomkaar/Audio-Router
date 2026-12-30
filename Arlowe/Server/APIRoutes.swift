import Foundation

/// The API's routes, translating requests for the model. The socket server calls `handle` on the main actor, so routes
/// touch AppModel directly, no locking.
///
///   GET    /v1/state               everything Raycast shows
///   PUT    /v1/rules/{bundleId}    route an app or change its rule:
///                                  body {"deviceUID"? | "followsSystemDefault"?, "appName"?, "volume"?, "muted"?}
///   DELETE /v1/rules/{bundleId}    stop routing it (the app follows the system default again)
///   PUT    /v1/rules/{bundleId}/volume
///                                  set the app's volume, and unmute it:
///                                  body {"volume", "device"? | "allDevices"?, "createRule"?}
///   PUT    /v1/rules/{bundleId}/mute
///                                  mute or unmute the app on every device it plays on: body {"muted", "createRule"?}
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
extension APIServer {
    func handle(_ request: HTTPRequest) -> HTTPResponse {
        // Rows are walked in declaration order; a path matches at most one row. Each closure captures `self`,
        // so handlers stay as methods and the table is a thin wiring layer. Throwing an `APIError` from a
        // handler lets `Route.dispatch` convert to the (status, code, message) that `APIRoutesTests` pins.
        let routes: [Route] = [
            Route("/v1/state", get: { _, _ in
                try Self.respond(json: self.stateForAPI())
            }),
            Route("/v1/events", get: { _, _ in
                .eventStream(self.events.subscribe())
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
            Route("/v1/rules/{bundleID}/volume", put: { req, cap in
                try self.putAppVolume(bundleID: cap("bundleID"), body: req.body)
            }),
            Route("/v1/rules/{bundleID}/mute", put: { req, cap in
                try self.putAppMute(bundleID: cap("bundleID"), body: req.body)
            }),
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

    // MARK: - Handlers

    // PUT /v1/system-volume: sets volume/mute on the default output.
    private func putSystemVolume(body: Data) throws(APIError) -> HTTPResponse {
        let put = try Self.decodeVolumeBody(body)
        try Self.apply(put, to: model.systemVolume, noDevice: .noDefaultOutput)
        guard let current = systemVolumeForAPI() else { throw .noDefaultOutput }
        return try Self.respond(json: current)
    }

    // PUT /v1/devices/{uid}/volume: same for any connected output, through its own watcher.
    private func putDeviceVolume(uid: String, body: Data) throws(APIError) -> HTTPResponse {
        let put = try Self.decodeVolumeBody(body)
        guard let device = model.devices.device(withUID: uid), let watcher = model.deviceVolumes[uid] else {
            throw .deviceNotFound(uid: uid, kind: .output)
        }
        try Self.apply(put, to: watcher, noDevice: .deviceNotFound(uid: uid, kind: .output))
        return try Self.respond(json: deviceForAPI(device))
    }

    // PUT /v1/input-devices/{uid}/volume: input gain and mute (setting gain never unmutes).
    private func putInputVolume(uid: String, body: Data) throws(APIError) -> HTTPResponse {
        let put = try Self.decodeVolumeBody(body)
        guard let device = model.devices.inputDevice(withUID: uid), let watcher = model.inputVolumes[uid] else {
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
            try model.setDefaultOutput(uid: put.deviceUID)
        } catch {
            throw APIError.from(error)
        }
        guard let device = model.devices.device(withUID: put.deviceUID) else {
            throw .deviceInBodyNotConnected(uid: put.deviceUID, kind: .output)
        }
        return try Self.respond(json: deviceForAPI(device))
    }

    // PUT /v1/default-input: mirror of /v1/default-output for the input side.
    private func putDefaultInput(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutDefaultInput = try Self.decodeBody(body, example: #"{"deviceUID": "…"}"#)
        guard !put.deviceUID.isEmpty else { throw .invalidBodyShape(expected: #"{"deviceUID": "…"}"#) }
        do {
            try model.setDefaultInput(uid: put.deviceUID)
        } catch {
            throw APIError.from(error)
        }
        guard let input = model.devices.inputDevice(withUID: put.deviceUID) else {
            throw .deviceInBodyNotConnected(uid: put.deviceUID, kind: .input)
        }
        return try Self.respond(json: inputDeviceForAPI(input))
    }

    // PUT /v1/active-device: only a connected device can be picked, like a rule's device.
    private func putActiveAudioDevice(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutActiveAudioDevice = try Self.decodeBody(body, example: #"{"deviceUID": "…"}"#)
        guard !put.deviceUID.isEmpty else { throw .invalidBodyShape(expected: #"{"deviceUID": "…"}"#) }
        do {
            try model.setActiveAudioDevice(uid: put.deviceUID)
        } catch {
            throw APIError.from(error)
        }
        guard let active = activeAudioDeviceForAPI() else { throw .savedButMissing(what: "active audio device") }
        return try Self.respond(json: active)
    }

    // DELETE /v1/active-device: 204 whether or not one was set.
    private func deleteActiveAudioDevice() throws(APIError) -> HTTPResponse {
        do {
            try model.resetActiveAudioDevice()
        } catch {
            throw APIError.from(error)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/settings: changes what's given, keeps the rest.
    private func putSettings(body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutSettings = try Self.decodeBody(body, example:
            #"{"showVolumeHUD": false}, {"volumeHUDPosition": "topLeft"} (topLeft, topMiddle, topRight), or {"mcp": {"enabled": true, "observe": true, "adjust": false, "route": false}}"#)
        var updated = model.store.settings
        if let show = put.showVolumeHUD { updated.showVolumeHUD = show }
        if let position = put.volumeHUDPosition { updated.volumeHUDPosition = position }
        if let mcp = put.mcp {
            if let enabled = mcp.enabled { updated.mcp.enabled = enabled }
            if let observe = mcp.observe { updated.mcp.observe = observe }
            if let adjust = mcp.adjust { updated.mcp.adjust = adjust }
            if let route = mcp.route { updated.mcp.route = route }
        }
        do {
            try model.store.setSettings(updated)
        } catch {
            throw .settingsSaveFailed(error)
        }
        return try Self.respond(json: settingsForAPI())
    }

    // PUT /v1/devices/{uid}/name — connected only. Blank or macOS's name goes back to macOS's.
    private func putDeviceName(uid: String, body: Data) throws(APIError) -> HTTPResponse {
        let put: API.PutDeviceName = try Self.decodeBody(body, example: #"{"name": "Desk Speakers"}"#)
        guard put.name.count <= Self.maxDeviceNameLength else {
            throw .invalidName(maxLength: Self.maxDeviceNameLength)
        }
        guard model.devices.anyDevice(withUID: uid) != nil else {
            throw .deviceNotFound(uid: uid, kind: .any)
        }
        do {
            try model.setDeviceName(put.name, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        // Answered as an output if it is one (as before inputs), else as the input it is.
        if let output = model.devices.device(withUID: uid) {
            return try Self.respond(json: deviceForAPI(output))
        }
        guard let input = model.devices.inputDevice(withUID: uid) else {
            throw .deviceNotFound(uid: uid, kind: .any)
        }
        return try Self.respond(json: inputDeviceForAPI(input))
    }

    // DELETE /v1/devices/{uid}/name — any UID, connected or not; 204 whether or not it was renamed.
    private func deleteDeviceName(uid: String) throws(APIError) -> HTTPResponse {
        do {
            try model.setDeviceName(nil, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/hidden-inputs/{uid}: any UID, connected or not.
    private func hideInput(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try model.setInputHidden(true, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        guard let hidden = model.store.hiddenInputs.first(where: { $0.deviceUID == uid }) else {
            throw .savedButMissing(what: "hidden input")
        }
        return try Self.respond(json: hiddenInputForAPI(hidden))
    }

    // DELETE /v1/hidden-inputs/{uid}: 204 whether or not it was hidden.
    private func showInput(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try model.setInputHidden(false, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/hidden-devices/{uid}: any UID, connected or not; connected name remembered so unplugged lookup works.
    private func hideDevice(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try model.setDeviceHidden(true, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        guard let hidden = model.store.hiddenDevices.first(where: { $0.deviceUID == uid }) else {
            throw .savedButMissing(what: "hidden device")
        }
        return try Self.respond(json: hiddenDeviceForAPI(hidden))
    }

    // DELETE /v1/hidden-devices/{uid}: 204 whether or not it was hidden.
    private func showDevice(uid: String) throws(APIError) -> HTTPResponse {
        guard !uid.isEmpty else { throw .invalidDevice(message: "Give a device UID") }
        do {
            try model.setDeviceHidden(false, uid: uid)
        } catch {
            throw .settingsSaveFailed(error)
        }
        return HTTPResponse(status: .noContent)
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
            guard model.devices.device(withUID: uid) != nil else {
                throw .deviceInBodyNotConnected(uid: uid, kind: .output)
            }
        }
        if let volume = put.volume, !(0...1).contains(volume) {
            throw .invalidVolume(got: volume)
        }

        // Bundle IDs are case-insensitive: update an existing rule whatever its spelling. Learned helpers are always
        // kept; so is the volume unless given (moving Music to other headphones shouldn't reset how loud it is).
        let key = model.existingRuleKey(for: bundleID) ?? bundleID
        let existing = model.store.rules[key]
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
            appName: put.appName ?? existing?.appName ?? model.processes.app(withBundleID: key)?.name,
            helperBundleIDs: existing?.helperBundleIDs ?? [],
            volume: put.volume ?? existing?.volume ?? 1,
            muted: put.muted ?? existing?.muted ?? false,
            extraDestinations: Array(existing?.extraDestinations ?? [])
        )
        do {
            try model.store.upsert(rule)
        } catch {
            throw .settingsSaveFailed(error)
        }
        // Reconcile now, so the response carries the rule's real status (the observation-triggered reconcile comes
        // a moment later and then finds nothing to do).
        model.reconcileNow()
        return try Self.respond(json: ruleForAPI(rule))
    }

    // DELETE /v1/rules/{bundleId}: 204 whether or not a rule existed.
    private func deleteRule(bundleID: String) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        do {
            try model.removeRule(bundleID: bundleID)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return HTTPResponse(status: .noContent)
    }

    // PUT /v1/rules/{bundleId}/volume: on the app's only device, one of them, or all. Unmutes there.
    private func putAppVolume(bundleID: String, body: Data) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        let put: API.PutAppVolume = try Self.decodeBody(body, example: #"{"volume": 0.5}"#)
        guard (0...1).contains(put.volume) else { throw .invalidVolume(got: put.volume) }
        let target: VolumeTarget
        switch (put.device, put.allDevices ?? false) {
        case (_?, true): throw .invalidBody(message: "Give device or allDevices, not both")
        case (let device?, false): target = .one(try Self.output(device))
        case (nil, true): target = .every
        case (nil, false): target = .onlyDevice
        }
        let rule: Rule
        do {
            rule = try model.setAppVolume(put.volume, bundleID: bundleID, on: target, createRule: put.createRule ?? false)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return try Self.respond(json: ruleForAPI(rule))
    }

    // PUT /v1/rules/{bundleId}/mute: every device the app plays on, in one change.
    private func putAppMute(bundleID: String, body: Data) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        let put: API.PutAppMute = try Self.decodeBody(body, example: #"{"muted": true}"#)
        let rule: Rule
        do {
            rule = try model.setAppMuted(put.muted, bundleID: bundleID, createRule: put.createRule ?? false)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return try Self.respond(json: ruleForAPI(rule))
    }

    // PUT /v1/rules/{bundleId}/destinations/{device}: also plays the app on `output`, or changes its level there.
    private func putDestination(bundleID: String, device: String, body: Data) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        let output = try Self.output(device)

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
            rule = try model.setDestination(bundleID: bundleID, output: output, volume: put.volume, muted: put.muted)
        } catch {
            throw APIError.from(error, bundleID: bundleID)
        }
        return try Self.respond(json: ruleForAPI(rule))
    }

    // DELETE /v1/rules/{bundleId}/destinations/{device}: 204 always; removing the last destination removes the rule.
    private func deleteDestination(bundleID: String, device: String) throws(APIError) -> HTTPResponse {
        guard Self.isValidBundleID(bundleID) else { throw .invalidBundleID(bundleID) }
        let output = try Self.output(device)
        do {
            try model.removeDestination(bundleID: bundleID, output: output)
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

    /// How requests name one of an app's devices: a UID, or `default` for the system default.
    private static func output(_ device: String) throws(APIError) -> Rule.Output {
        guard !device.isEmpty else { throw .invalidDevice(message: #"Give a device UID, or "default""#) }
        return device == "default" ? .systemDefault : .device(uid: device)
    }

    /// Reverse-DNS style: letters, digits, '.', '-', '_'. Also keeps '/' and spaces out of settings.json keys.
    static func isValidBundleID(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && bundleID.count <= 255
            && bundleID.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    /// Longer names are refused: they'd only be cut off in every list.
    static let maxDeviceNameLength = 100
}
