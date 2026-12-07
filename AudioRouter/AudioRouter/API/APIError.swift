import Foundation

/// The error body every failed API request gets, so the Raycast side handles all failures the same way:
/// ```json
/// { "error" : { "code" : "device_not_found", "message" : "No connected output device with UID …" } }
/// ```
/// `code` is stable and meant for programs (switch on it); `message` is for people (show it in a toast).
struct APIErrorBody: Codable, Equatable, Sendable {
    struct Detail: Codable, Equatable, Sendable {
        let code: String
        let message: String
    }

    let error: Detail
}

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
}
