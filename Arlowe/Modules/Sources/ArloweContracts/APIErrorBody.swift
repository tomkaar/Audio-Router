/// The error body every failed API request gets, so every client handles all failures the same way:
/// ```json
/// { "error" : { "code" : "device_not_found", "message" : "No connected output device with UID …" } }
/// ```
/// `code` is stable and meant for programs (switch on it); `message` is for people (show it in a toast).
///
/// In ArloweContracts because both sides need it: the server writes it (Server/APIError.swift), the API client reads it
/// (APIClient.swift).
public struct APIErrorBody: Codable, Equatable, Sendable {
    public struct Detail: Codable, Equatable, Sendable {
        public let code: String
        public let message: String

        public init(code: String, message: String) {
            self.code = code
            self.message = message
        }
    }

    public let error: Detail

    public init(error: Detail) {
        self.error = error
    }
}
