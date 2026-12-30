import Foundation

/// Sends a plan's requests one after another. The API has no "all at once" call, so when one fails partway the
/// error says what already changed (decision Q9): the user can then see where things stand.
struct RequestSender {
    var send: (PlannedRequest) throws(APIClient.Failure) -> Void

    static func live(client: APIClient = APIClient()) -> RequestSender {
        RequestSender { (request) throws(APIClient.Failure) in
            switch request.action {
            case .putAppOutput(_, let body): try client.put(request.path, body: body)
            case .putAppVolume(_, let body): try client.put(request.path, body: body)
            case .putAppMute(_, let body): try client.put(request.path, body: body)
            case .putDestination(_, _, let body): try client.put(request.path, body: body)
            case .putDeviceVolume(_, let body): try client.put(request.path, body: body)
            case .putDefaultOutput(let body): try client.put(request.path, body: body)
            case .putDeviceName(_, let body): try client.put(request.path, body: body)
            case .putInputVolume(_, let body): try client.put(request.path, body: body)
            case .putDefaultInput(let body): try client.put(request.path, body: body)
            case .putActiveDevice(let body): try client.put(request.path, body: body)
            case .putSettings(let body): try client.put(request.path, body: body)
            case .putHidden: _ = try client.request("PUT", request.path)
            case .deleteRule, .deleteDestination, .deleteActiveDevice, .deleteHidden, .deleteDeviceName:
                try client.delete(request.path)
            }
        }
    }

    func run(_ requests: [PlannedRequest]) throws {
        for (index, request) in requests.enumerated() {
            do throws(APIClient.Failure) {
                try send(request)
            } catch {
                guard index > 0 else { throw error }
                let done = Words.list(requests[..<index].map(\.label))
                throw CLIError.failed("\(error.description) (already done: \(done); not done: \(Words.list(requests[index...].map(\.label))))")
            }
        }
    }
}
