import Foundation

/// One API request a command will make, as a value: plans return these, so tests check exactly what would be sent
/// without a socket. `RequestSender` sends them.
struct PlannedRequest: Equatable {
    enum Action: Equatable {
        /// `PUT /v1/rules/{bundleId}`: create a rule, or change its main destination or level.
        case putRule(API.PutRule)
        /// `PUT /v1/rules/{bundleId}/destinations/{device}`: add a device, or change the level on one.
        case putDestination(device: String, API.PutDestination)
        /// `DELETE /v1/rules/{bundleId}`: stop routing the app.
        case deleteRule
        /// `DELETE /v1/rules/{bundleId}/destinations/{device}`: stop playing it on one device.
        case deleteDestination(device: String)
    }

    let bundleId: String
    let action: Action
    /// What it's about, for a partial-failure message: a device name.
    let label: String

    var method: String {
        switch action {
        case .putRule, .putDestination: "PUT"
        case .deleteRule, .deleteDestination: "DELETE"
        }
    }

    var path: String {
        let rule = "/v1/rules/\(APIClient.pathSegment(bundleId))"
        switch action {
        case .putRule, .deleteRule: return rule
        case .putDestination(let device, _), .deleteDestination(let device):
            return "\(rule)/destinations/\(APIClient.pathSegment(device))"
        }
    }
}

/// What a command will do: the requests, in order, and the line it prints once they're all done.
struct Plan: Equatable {
    var requests: [PlannedRequest]
    var message: String
}
