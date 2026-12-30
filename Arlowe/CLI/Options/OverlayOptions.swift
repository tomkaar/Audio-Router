import ArgumentParser
import ArloweContracts

/// `on` | `off`. An enum, so ArgumentParser checks the value (exit 64) and completes it without asking the app.
enum OnOff: String, CaseIterable, ExpressibleByArgument {
    case on, off

    var isOn: Bool { self == .on }
}

/// Where the volume overlay shows, as typed (`top-left`), for the API's `VolumeHUDPosition` (`topLeft`).
enum OverlayPosition: String, CaseIterable, ExpressibleByArgument {
    case topLeft = "top-left"
    case topMiddle = "top-middle"
    case topRight = "top-right"

    init(_ position: VolumeHUDPosition) {
        self = switch position {
        case .topLeft: .topLeft
        case .topMiddle: .topMiddle
        case .topRight: .topRight
        }
    }

    var api: VolumeHUDPosition {
        switch self {
        case .topLeft: .topLeft
        case .topMiddle: .topMiddle
        case .topRight: .topRight
        }
    }

    /// "top left", for messages.
    var words: String { rawValue.replacingOccurrences(of: "-", with: " ") }
}
