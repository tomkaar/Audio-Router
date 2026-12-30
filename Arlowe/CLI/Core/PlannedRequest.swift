import Foundation

/// One API request a command will make, as a value: plans return these, so tests check exactly what would be sent
/// without a socket. `RequestSender` sends them.
struct PlannedRequest: Equatable {
    enum Action: Equatable {
        /// `PUT /v1/rules/{bundleId}/output`: play the app only on a device, or also there.
        case putAppOutput(bundleId: String, API.PutAppOutput)
        /// `PUT /v1/rules/{bundleId}/volume`: the app's volume on one or all of its devices, unmuting it there.
        case putAppVolume(bundleId: String, API.PutAppVolume)
        /// `PUT /v1/rules/{bundleId}/mute`: mute or unmute the app on every device it plays on.
        case putAppMute(bundleId: String, API.PutAppMute)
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
        /// `PUT /v1/input-devices/{uid}/volume`: an input's gain and/or mute.
        case putInputVolume(uid: String, API.PutVolume)
        /// `PUT /v1/default-input`: make an input the default input.
        case putDefaultInput(API.PutDefaultInput)
        /// `PUT /v1/active-device`: the volume keys control this device.
        case putActiveDevice(API.PutActiveAudioDevice)
        /// `DELETE /v1/active-device`: the volume keys are macOS's again.
        case deleteActiveDevice
        /// `PUT /v1/settings`: the app's preferences; fields left out keep their value.
        case putSettings(API.PutSettings)
        /// `PUT /v1/hidden-devices/{uid}` or `/v1/hidden-inputs/{uid}`: hide a device from the lists. No body.
        case putHidden(DeviceSide, uid: String)
        /// `DELETE` of the same: show it again.
        case deleteHidden(DeviceSide, uid: String)
        /// `PUT /v1/devices/{uid}/name`: Arlowe's own name for a device (outputs and inputs alike).
        case putDeviceName(uid: String, API.PutDeviceName)
        /// `DELETE /v1/devices/{uid}/name`: macOS's name again.
        case deleteDeviceName(uid: String)
    }

    let action: Action
    /// What it's about, for a partial-failure message: a device name.
    let label: String

    var method: String {
        switch action {
        case .putAppOutput, .putAppVolume, .putAppMute, .putDestination, .putDeviceVolume, .putDefaultOutput,
             .putInputVolume, .putDefaultInput, .putActiveDevice, .putSettings, .putHidden, .putDeviceName: "PUT"
        case .deleteRule, .deleteDestination, .deleteActiveDevice, .deleteHidden, .deleteDeviceName: "DELETE"
        }
    }

    var path: String {
        switch action {
        case .deleteRule(let bundleId):
            Self.rule(bundleId)
        case .putAppOutput(let bundleId, _):
            "\(Self.rule(bundleId))/output"
        case .putAppVolume(let bundleId, _):
            "\(Self.rule(bundleId))/volume"
        case .putAppMute(let bundleId, _):
            "\(Self.rule(bundleId))/mute"
        case .putDestination(let bundleId, let device, _), .deleteDestination(let bundleId, let device):
            "\(Self.rule(bundleId))/destinations/\(APIClient.pathSegment(device))"
        case .putDeviceVolume(let uid, _):
            "/v1/devices/\(APIClient.pathSegment(uid))/volume"
        case .putDefaultOutput:
            "/v1/default-output"
        case .putInputVolume(let uid, _):
            "/v1/input-devices/\(APIClient.pathSegment(uid))/volume"
        case .putDefaultInput:
            "/v1/default-input"
        case .putActiveDevice, .deleteActiveDevice:
            "/v1/active-device"
        case .putSettings:
            "/v1/settings"
        case .putHidden(let side, let uid), .deleteHidden(let side, let uid):
            "\(side.hiddenPath)/\(APIClient.pathSegment(uid))"
        case .putDeviceName(let uid, _), .deleteDeviceName(let uid):
            "/v1/devices/\(APIClient.pathSegment(uid))/name"
        }
    }

    private static func rule(_ bundleId: String) -> String {
        "/v1/rules/\(APIClient.pathSegment(bundleId))"
    }
}

/// Outputs and inputs are hidden separately (a device with a mic and a speaker can be hidden as one and not the
/// other), so the hide requests say which side.
enum DeviceSide: Equatable {
    case output, input

    var hiddenPath: String {
        switch self {
        case .output: "/v1/hidden-devices"
        case .input: "/v1/hidden-inputs"
        }
    }
}

/// What a command will do: the requests, in order, and the line it prints once they're all done.
struct Plan: Equatable {
    var requests: [PlannedRequest]
    var message: String
}
