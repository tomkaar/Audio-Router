/// What to tap.
public enum RouteTarget: Hashable, Sendable, CustomStringConvertible {
    /// By bundle ID (macOS 26). With process restore, the tap follows the app across relaunches (spike 1.5b).
    /// Only matches processes whose *own* bundle ID is listed, so helpers need their own entries (1.5d).
    case bundleIDs([String])
    /// By HAL process object ID (`AudioObjectID`). Tied to those exact processes: gone when they quit.
    case processObjects([UInt32])

    public var description: String {
        switch self {
        case .bundleIDs(let ids): ids.joined(separator: "+")
        case .processObjects(let objects): "objects-" + objects.map(String.init).joined(separator: "+")
        }
    }
}

/// Why a route couldn't start. The Router shows `description` as the rule's error status.
public enum RouteError: Error, Equatable, CustomStringConvertible {
    /// The output device isn't connected (right now).
    case outputDeviceNotFound(uid: String)
    /// Anything else, described for people.
    case failed(String)

    public var description: String {
        switch self {
        case .outputDeviceNotFound(let uid): "Output device not connected (\(uid))"
        case .failed(let message): message
        }
    }
}
