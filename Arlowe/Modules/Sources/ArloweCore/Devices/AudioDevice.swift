/// An audio device: an output we can route an app to, an input (a microphone), or both (EarPods: one device, one UID,
/// listed in both). A plain value snapshot, safe to pass anywhere.
///
/// Identity is the **UID** (`id`), not the `AudioDeviceID`: the UID survives unplugging, reconnecting and reboots,
/// while the HAL may hand out a new `objectID` each time the device reappears. Rules (step 2.4) store UIDs. The
/// `objectID` is only a hint and gets resolved again from the UID right before use.
public struct AudioDevice: Identifiable, Hashable, Sendable {
    public var id: String { uid }

    public let uid: String
    /// CoreAudio's `AudioDeviceID`.
    public let objectID: UInt32
    /// The name Arlowe Audio Router shows everywhere: the user's own (settings.json `deviceSettings`), else `systemName`.
    /// `AudioDevices` fills it in; a device from the `DeviceMonitor` has `systemName` here.
    public private(set) var name: String
    /// macOS's name for the device, from its driver. What settings.json remembers it by.
    public let systemName: String
    public let transport: Transport
    /// 0 for an input-only device (the MacBook mic).
    public let outputChannels: Int
    /// 0 for an output-only device (speakers, a monitor).
    public let inputChannels: Int

    public init(uid: String, objectID: UInt32, name: String, transport: Transport, outputChannels: Int,
         inputChannels: Int = 0) {
        self.uid = uid
        self.objectID = objectID
        self.name = name
        self.systemName = name
        self.transport = transport
        self.outputChannels = outputChannels
        self.inputChannels = inputChannels
    }

    /// The same device under the user's name, or macOS's again with nil.
    public func named(_ customName: String?) -> AudioDevice {
        var copy = self
        copy.name = customName ?? systemName
        return copy
    }
}

// MARK: - Transport

extension AudioDevice {
    /// How a device is connected. Mostly for display, but `isBluetooth` matters in step 2.2: tap drift compensation
    /// causes crackle on Bluetooth outputs.
    public enum Transport: Hashable, Sendable, CustomStringConvertible {
        case builtIn, usb, bluetooth, bluetoothLE, hdmi, displayPort, airPlay, thunderbolt, virtual, aggregate
        /// With CoreAudio's own code for it.
        case other(UInt32)

        public var isBluetooth: Bool { self == .bluetooth || self == .bluetoothLE }

        public var description: String {
            switch self {
            case .builtIn: "Built-in"
            case .usb: "USB"
            case .bluetooth: "Bluetooth"
            case .bluetoothLE: "Bluetooth LE"
            case .hdmi: "HDMI"
            case .displayPort: "DisplayPort"
            case .airPlay: "AirPlay"
            case .thunderbolt: "Thunderbolt"
            case .virtual: "Virtual"
            case .aggregate: "Aggregate"
            case .other(let code): "Other ('\(fourCharCode(code))')"
            }
        }
    }
}
