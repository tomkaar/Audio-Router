import Foundation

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
