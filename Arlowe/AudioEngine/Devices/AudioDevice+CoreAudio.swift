import ArloweCore
import CoreAudio

/// Reading `AudioDevice`s from the HAL.
extension AudioDevice {
    /// Prefix for the private aggregate devices Arlowe Audio Router creates (step 1.4). They are private, but still visible to
    /// our own process, so we filter them out. Orphan cleanup (step 2.7) also finds leftovers by this prefix.
    static let ownAggregatePrefix = "Arlowe-"

    /// The devices worth showing, from one read of the device list, each list sorted by name: the outputs, and the
    /// inputs. A device with both directions is in both.
    struct Scan: Equatable {
        var outputs: [AudioDevice]
        var inputs: [AudioDevice]
    }

    /// Throws only if the device *list* can't be read. A single device that fails to read (e.g. it was unplugged
    /// mid-scan) is skipped.
    static func currentDevices() throws -> Scan {
        let all = try AudioObjectID.readDeviceList()
            .compactMap { try? AudioDevice(objectID: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Scan(outputs: all.filter { $0.outputChannels > 0 }, inputs: all.filter { $0.inputChannels > 0 })
    }

    /// Reads a device and returns nil if it shouldn't be listed in either direction (see `shouldList`).
    init?(objectID: AudioDeviceID) throws {
        let name = try objectID.readName()
        let isAggregate = try objectID.readClassID() == kAudioAggregateDeviceClassID
        let isHidden = objectID.readIsHidden()
        let outputStreams = try objectID.readStreams(scope: .output).count
        let inputStreams = try objectID.readStreams(scope: .input).count
        func listed(_ streams: Int) -> Bool {
            Self.shouldList(name: name, isAggregate: isAggregate, isHidden: isHidden, streamCount: streams)
        }
        let isOutput = listed(outputStreams)
        let isInput = listed(inputStreams)
        guard isOutput || isInput else { return nil }

        self.init(
            uid: try objectID.readDeviceUID(),
            objectID: objectID,
            name: name,
            transport: Transport(rawValue: try objectID.readTransportType()),
            outputChannels: isOutput ? try objectID.readChannelCount(scope: .output) : 0,
            inputChannels: isInput ? try objectID.readChannelCount(scope: .input) : 0
        )
    }

    /// The filter for one direction, as a pure function so it can be unit-tested without real devices. Its rules:
    ///   1. it must have streams in that direction (the MacBook mic has no output streams, the speakers no input),
    ///   2. it must not be hidden by its driver,
    ///   3. it must not be one of *our own* aggregates (they have the tap as an input too). User-made aggregates
    ///      (Audio MIDI Setup) stay in.
    static func shouldList(name: String, isAggregate: Bool, isHidden: Bool, streamCount: Int) -> Bool {
        guard streamCount > 0, !isHidden else { return false }
        if isAggregate && name.hasPrefix(ownAggregatePrefix) { return false }
        return true
    }
}

extension AudioDevice.Transport {
    /// From `kAudioDevicePropertyTransportType`.
    init(rawValue: UInt32) {
        switch rawValue {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeBluetooth: self = .bluetooth
        case kAudioDeviceTransportTypeBluetoothLE: self = .bluetoothLE
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeThunderbolt: self = .thunderbolt
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypeAggregate: self = .aggregate
        default: self = .other(rawValue)
        }
    }
}
