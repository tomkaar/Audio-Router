import ArloweContracts
import ArloweCore
import Foundation

/// A refused API call, as a semantic value: what went wrong, not what HTTP status it maps to. The dispatcher
/// catches an `APIError` from a handler and produces the HTTP response through `toHTTPResponse()`, so
/// handlers never spell out status codes, codes, or message prefixes — every (status, code, message) triple
/// lives in one place.
///
/// Per-domain conversions (`from(_: DeviceVolumeError, …)`, etc.) translate the model's typed errors into
/// `APIError` at the handler's `catch`, so domain enums stay internal to the model and the API layer owns the
/// HTTP shape.
enum APIError: Error {
    // 400 Bad Request — body shape or value
    case invalidBodyShape(expected: String)          // becomes "Expected a JSON body like {expected}"
    case invalidBody(message: String)                // bespoke invalid_body message
    case invalidVolume(got: Double)
    case invalidBundleID(String)
    case invalidDevice(message: String)              // "Give a device UID" variants
    case invalidName(maxLength: Int)
    case deviceInBodyNotConnected(uid: String, kind: DeviceKind)   // UID came from the request body: 400
    case noDefaultOutput
    case volumeUnsupported(message: String)

    // 404 Not Found — a path targets a missing resource
    case deviceNotFound(uid: String, kind: DeviceKind)             // UID came from the path: 404
    case ruleNotFound(bundleID: String)
    case destinationNotFound(message: String)                      // the app has a rule, but doesn't play there
    case routeNotFound(method: String, path: String)

    // 409 Conflict
    case severalDevices(bundleID: String, count: Int)

    // 405 Method Not Allowed
    case methodNotAllowed(allow: [String])

    // 500 Internal Server Error
    case coreAudioError(message: String)
    case saveFailed(message: String)                 // full message, e.g. "Couldn't save settings.json: ..."
    case savedButMissing(what: String)               // "The {what} didn't stick" (we saved, re-read, didn't find it)
    case encodingFailed(String)

    enum DeviceKind: Sendable {
        case output, input, any

        /// "output" / "input" / "audio" — inserted into messages like "No connected X device with UID …".
        var noun: String {
            switch self {
            case .output: "output"
            case .input: "input"
            case .any: "audio"
            }
        }
    }
}

// MARK: - Response

extension APIError {
    /// The byte-identical HTTP response for this error. `APIRoutesTests` pins the status, code, and message
    /// for every case here; any change ripples through those tests.
    func toHTTPResponse() -> HTTPResponse {
        switch self {
        case .invalidBodyShape(let expected):
            return .error(.badRequest, code: "invalid_body", message: "Expected a JSON body like \(expected)")
        case .invalidBody(let message):
            return .error(.badRequest, code: "invalid_body", message: message)
        case .invalidVolume(let got):
            return .error(.badRequest, code: "invalid_volume", message: "volume must be between 0 and 1, got \(got)")
        case .invalidBundleID(let id):
            return .error(.badRequest, code: "invalid_bundle_id",
                          message: "\"\(id)\" is not a bundle ID (letters, digits, '.', '-', '_')")
        case .invalidDevice(let message):
            return .error(.badRequest, code: "invalid_device", message: message)
        case .invalidName(let maxLength):
            return .error(.badRequest, code: "invalid_name",
                          message: "A device name can be at most \(maxLength) characters")
        case .deviceInBodyNotConnected(let uid, let kind):
            return .error(.badRequest, code: "device_not_found",
                          message: "No connected \(kind.noun) device with UID \(uid)")
        case .noDefaultOutput:
            return .error(.badRequest, code: "no_default_output", message: "There's no default output device")
        case .volumeUnsupported(let message):
            return .error(.badRequest, code: "volume_unsupported", message: message)
        case .deviceNotFound(let uid, let kind):
            return .error(.notFound, code: "device_not_found",
                          message: "No connected \(kind.noun) device with UID \(uid)")
        case .ruleNotFound(let bundleID):
            return .error(.notFound, code: "rule_not_found",
                          message: "No rule for \(bundleID): route it first with PUT /v1/rules/\(bundleID)")
        case .destinationNotFound(let message):
            return .error(.notFound, code: "destination_not_found", message: message)
        case .severalDevices(let bundleID, let count):
            return .error(.conflict, code: "several_devices",
                          message: "\(bundleID) plays on \(count) devices: give device, or allDevices: true")
        case .routeNotFound(let method, let path):
            return .error(.notFound, code: "not_found", message: "No route for \(method) \(path)")
        case .methodNotAllowed(let allow):
            return .methodNotAllowed(allow: allow)
        case .coreAudioError(let message):
            return .error(.internalServerError, code: "coreaudio_error", message: message)
        case .saveFailed(let message):
            return .error(.internalServerError, code: "save_failed", message: message)
        case .savedButMissing(let what):
            return .error(.internalServerError, code: "save_failed", message: "The \(what) didn't stick")
        case .encodingFailed(let describing):
            return .error(.internalServerError, code: "encoding_failed", message: describing)
        }
    }

    /// The standard settings.json save failure, with the thrown error's localized description. Used by every
    /// `catch` on `store.save*` / `store.setSettings` / `store.upsert` so the "Couldn't save settings.json: X"
    /// prefix lives in one place.
    static func settingsSaveFailed(_ error: Error) -> APIError {
        .saveFailed(message: "Couldn't save settings.json: \(error.localizedDescription)")
    }
}

// MARK: - Domain error translation

extension APIError {
    /// Translate a `DeviceVolumeError` (from `setVolume`/`setMuted` on a `DeviceVolumeControl`). The `noDevice`
    /// variant differs per route: `/v1/system-volume` has no default output (`.noDefaultOutput`, 400), while
    /// `/v1/devices/{uid}/volume` has a missing device named in the path (`.deviceNotFound(...)`, 404).
    static func from(_ error: DeviceVolumeError, noDevice: APIError) -> APIError {
        switch error {
        case .noDevice: noDevice
        case .unsupported(let message): .volumeUnsupported(message: message)
        case .failed(let message): .coreAudioError(message: message)
        }
    }

    static func from(_ error: VolumeKeysChangeError) -> APIError {
        switch error {
        case .deviceNotFound(let uid): .deviceInBodyNotConnected(uid: uid, kind: .output)
        case .saveFailed: .saveFailed(message: error.description)  // description already has the "Couldn't save…" prefix
        }
    }

    /// `bundleID` is passed in because the rule_not_found message includes it and `RuleChangeError` only
    /// carries the bundle for the ruleNotFound variant.
    static func from(_ error: RuleChangeError, bundleID: String) -> APIError {
        switch error {
        case .ruleNotFound: .ruleNotFound(bundleID: bundleID)
        case .destinationNotFound: .destinationNotFound(message: error.description)
        case .outputNeeded: .invalidBody(message: "A new rule needs deviceUID or followsSystemDefault: true")
        case .severalDevices(_, let count): .severalDevices(bundleID: bundleID, count: count)
        case .deviceNotFound(let uid): .deviceInBodyNotConnected(uid: uid, kind: .output)
        case .saveFailed: .saveFailed(message: error.description)
        }
    }

    static func from(_ error: DefaultOutputError) -> APIError {
        switch error {
        case .notConnected(let uid): .deviceInBodyNotConnected(uid: uid, kind: .output)
        case .failed(let message): .coreAudioError(message: message)
        }
    }

    static func from(_ error: DefaultInputError) -> APIError {
        switch error {
        case .notConnected(let uid): .deviceInBodyNotConnected(uid: uid, kind: .input)
        case .failed(let message): .coreAudioError(message: message)
        }
    }
}

// MARK: - HTTPResponse helpers used by toHTTPResponse()

extension HTTPResponse {
    static func error(_ status: HTTPStatus, code: String, message: String) -> HTTPResponse {
        // Encoding two strings can't fail; the fallback only keeps this non-throwing.
        (try? .json(APIErrorBody(error: .init(code: code, message: message)), status: status))
            ?? HTTPResponse(status: status)
    }

    /// For requests the parser rejected: the status says what kind, `reason` says what exactly.
    static func error(_ status: HTTPStatus, reason: String) -> HTTPResponse {
        let code = status.reason.lowercased().replacingOccurrences(of: " ", with: "_")  // "Bad Request" → "bad_request"
        return .error(status, code: code, message: reason)
    }

    /// 405 with the `Allow` header HTTP requires: which methods this path does accept.
    static func methodNotAllowed(allow methods: [String]) -> HTTPResponse {
        var response = HTTPResponse.error(.methodNotAllowed, code: "method_not_allowed",
                                          message: "Allowed: \(methods.joined(separator: ", "))")
        response.headers.append(("Allow", methods.joined(separator: ", ")))
        return response
    }
}
