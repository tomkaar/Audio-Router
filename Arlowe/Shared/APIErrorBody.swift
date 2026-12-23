/// The error body every failed API request gets, so every client handles all failures the same way:
/// ```json
/// { "error" : { "code" : "device_not_found", "message" : "No connected output device with UID …" } }
/// ```
/// `code` is stable and meant for programs (switch on it); `message` is for people (show it in a toast).
///
/// In Shared/ because both sides need it: the server writes it (App/Server/APIError.swift), the API client reads it
/// (APIClient.swift).
struct APIErrorBody: Codable, Equatable, Sendable {
    struct Detail: Codable, Equatable, Sendable {
        let code: String
        let message: String
    }

    let error: Detail
}
