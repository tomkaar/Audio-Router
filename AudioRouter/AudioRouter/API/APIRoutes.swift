import Foundation

/// The API's routes, on the model they read and change. The socket server calls `handleAPI` on the main actor, so
/// routes touch AppModel directly, no locking.
///
///   GET    /v1/state               everything Raycast shows
///   PUT    /v1/rules/{bundleId}    route an app: body {"deviceUID": "…", "appName": "…"?}
///   DELETE /v1/rules/{bundleId}    stop routing it (the app follows the system default again)
extension AppModel {
    func handleAPI(_ request: HTTPRequest) -> HTTPResponse {
        let segments = request.pathSegments
        switch segments {
        case ["v1", "state"]:
            guard request.method == "GET" else { return .methodNotAllowed(allow: ["GET"]) }
            return Self.respond(json: stateForAPI())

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

        default:
            return .error(.notFound, code: "not_found", message: "No route for \(request.method) \(request.path)")
        }
    }

    // MARK: - GET /v1/state

    func stateForAPI() -> API.State {
        API.State(
            version: AudioRouterApp.version,
            permission: permission.status.rawValue,
            devices: devices.devices.map { device in
                API.Device(uid: device.uid, name: device.name, transport: device.transport.apiCode,
                           isDefault: device.uid == devices.defaultOutputUID)
            },
            apps: processes.apps.map { API.App(bundleId: $0.bundleID, name: $0.name, isPlaying: $0.isPlaying) },
            rules: store.rules.values
                .map(ruleForAPI)
                .sorted { ($0.appName ?? $0.bundleId).lowercased() < ($1.appName ?? $1.bundleId).lowercased() }
        )
    }

    private func ruleForAPI(_ rule: Rule) -> API.Rule {
        let status = router.statuses[rule.bundleID]
        var errorMessage: String?
        if case .error(let message) = status { errorMessage = message }
        return API.Rule(
            bundleId: rule.bundleID,
            appName: rule.appName ?? processes.app(withBundleID: rule.bundleID)?.name,
            deviceUID: rule.deviceUID,
            deviceName: devices.device(withUID: rule.deviceUID)?.name,
            status: status?.code ?? "pending",   // "pending": saved, not reconciled yet (only before start)
            error: errorMessage
        )
    }

    // MARK: - PUT / DELETE /v1/rules/{bundleId}

    private func putRule(bundleID: String, body: Data) -> HTTPResponse {
        let put: API.PutRule
        do {
            put = try JSONDecoder().decode(API.PutRule.self, from: body)
        } catch {
            return .error(.badRequest, code: "invalid_body",
                          message: #"Expected a JSON body like {"deviceUID": "…", "appName": "…"}"#)
        }
        guard !put.deviceUID.isEmpty else {
            return .error(.badRequest, code: "invalid_body", message: "deviceUID must not be empty")
        }
        // Route only to what's connected: a typo'd UID would otherwise sit at "device-missing" forever.
        guard devices.device(withUID: put.deviceUID) != nil else {
            return .error(.badRequest, code: "device_not_found",
                          message: "No connected output device with UID \(put.deviceUID)")
        }

        // Bundle IDs are case-insensitive: update an existing rule whatever its spelling, keeping learned helpers
        // and the volume (moving Music to other headphones shouldn't reset how loud it is).
        let key = existingKey(for: bundleID) ?? bundleID
        let existing = store.rules[key]
        let rule = Rule(
            bundleID: key,
            deviceUID: put.deviceUID,
            appName: put.appName ?? existing?.appName ?? processes.app(withBundleID: key)?.name,
            helperBundleIDs: existing?.helperBundleIDs ?? [],
            volume: existing?.volume ?? 1
        )
        do {
            try store.upsert(rule)
        } catch {
            return .error(.internalServerError, code: "save_failed", message: "Couldn't save rules.json: \(error.localizedDescription)")
        }
        // Reconcile now, so the response carries the rule's real status (the observation-triggered reconcile comes
        // a moment later and then finds nothing to do).
        reconcileNow()
        return Self.respond(json: ruleForAPI(rule))
    }

    private func deleteRule(bundleID: String) -> HTTPResponse {
        // 204 whether or not a rule existed: deleting is idempotent, so the client never has to check first.
        if let key = existingKey(for: bundleID) {
            do {
                try store.remove(bundleID: key)
            } catch {
                return .error(.internalServerError, code: "save_failed", message: "Couldn't save rules.json: \(error.localizedDescription)")
            }
            reconcileNow()
        }
        return HTTPResponse(status: .noContent)
    }

    // MARK: - Helpers

    private func existingKey(for bundleID: String) -> String? {
        store.rules.keys.first { $0.caseInsensitiveCompare(bundleID) == .orderedSame }
    }

    /// Reverse-DNS style: letters, digits, '.', '-', '_'. Also keeps '/' and spaces out of rules.json keys.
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
