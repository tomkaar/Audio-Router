import ArloweCore

/// How the API spells a device's transport (`devices[].transport`). Here, not in ArloweContracts, because
/// `AudioDevice` is the app's own type: the shared models stay free of app types, so the command line tool can compile
/// them on their own.
extension AudioDevice.Transport {
    /// Stable spelling for the API, independent of the menu's `description`.
    var apiCode: String {
        switch self {
        case .builtIn: "built-in"
        case .usb: "usb"
        case .bluetooth: "bluetooth"
        case .bluetoothLE: "bluetooth-le"
        case .hdmi: "hdmi"
        case .displayPort: "displayport"
        case .airPlay: "airplay"
        case .thunderbolt: "thunderbolt"
        case .virtual: "virtual"
        case .aggregate: "aggregate"
        case .other: "other"
        }
    }
}
