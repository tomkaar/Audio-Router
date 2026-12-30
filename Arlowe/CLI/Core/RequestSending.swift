import ArloweContracts
import Foundation

extension PlannedRequest {
    func send(with client: APIClient = APIClient()) throws(APIClient.Failure) {
        switch self {
        case .putAppOutput(_, let body): try client.put(path, body: body)
        case .putAppVolume(_, let body): try client.put(path, body: body)
        case .putAppMute(_, let body): try client.put(path, body: body)
        case .putDestination(_, _, let body): try client.put(path, body: body)
        case .putDeviceVolume(_, let body): try client.put(path, body: body)
        case .putDefaultOutput(let body): try client.put(path, body: body)
        case .putDeviceName(_, let body): try client.put(path, body: body)
        case .putInputVolume(_, let body): try client.put(path, body: body)
        case .putDefaultInput(let body): try client.put(path, body: body)
        case .putActiveDevice(let body): try client.put(path, body: body)
        case .putSettings(let body): try client.put(path, body: body)
        case .putHidden: _ = try client.request("PUT", path)
        case .deleteRule, .deleteDestination, .deleteActiveDevice, .deleteHidden, .deleteDeviceName:
            try client.delete(path)
        }
    }
}
