import Foundation

/// One API request a command will make, as a value: plans return these, so tests check exactly what would be sent
/// without a socket. `RequestSender` sends them.
struct PlannedRequest: Equatable {
    enum Action: Equatable {
        /// `PUT /v1/rules/{bundleId}`: create a rule, or change its main destination or level.
        case putRule(bundleId: String, API.PutRule)
        /// `PUT /v1/rules/{bundleId}/destinations/{device}`: add a device, or change the level on one.
        case putDestination(bundleId: String, device: String, API.PutDestination)
        /// `DELETE /v1/rules/{bundleId}`: stop routing the app.
        case deleteRule(bundleId: String)
        /// `DELETE /v1/rules/{bundleId}/destinations/{device}`: stop playing it on one device.
        case deleteDestination(bundleId: String, device: String)
        /// `PUT /v1/devices/{uid}/volume`: a device's own volume and/or mute.
        case putDeviceVolume(uid: String, API.PutVolume)
        /// `PUT /v1/default-output`: make a device the default output.
        case putDefaultOutput(API.PutDefaultOutput)
    }

    let action: Action
    /// What it's about, for a partial-failure message: a device name.
    let label: String

    var method: String {
        switch action {
        case .putRule, .putDestination, .putDeviceVolume, .putDefaultOutput: "PUT"
        case .deleteRule, .deleteDestination: "DELETE"
        }
    }

    var path: String {
        switch action {
        case .putRule(let bundleId, _), .deleteRule(let bundleId):
            Self.rule(bundleId)
        case .putDestination(let bundleId, let device, _), .deleteDestination(let bundleId, let device):
            "\(Self.rule(bundleId))/destinations/\(APIClient.pathSegment(device))"
        case .putDeviceVolume(let uid, _):
            "/v1/devices/\(APIClient.pathSegment(uid))/volume"
        case .putDefaultOutput:
            "/v1/default-output"
        }
    }

    private static func rule(_ bundleId: String) -> String {
        "/v1/rules/\(APIClient.pathSegment(bundleId))"
    }
}

/// What a command will do: the requests, in order, and the line it prints once they're all done.
struct Plan: Equatable {
    var requests: [PlannedRequest]
    var message: String
}
