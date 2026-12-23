import CoreAudio
import Foundation

// Device-level reads on top of the generic helpers in AudioObjectID+Properties.swift.
// (`AudioDeviceID` is just a typealias for `AudioObjectID`; these only make sense on device objects.)

extension AudioObjectID {
    // MARK: System-level

    /// Every audio device the HAL knows about: inputs, outputs, virtual devices and aggregates.
    static func readDeviceList() throws -> [AudioDeviceID] {
        try AudioObjectID.system.readArray(kAudioHardwarePropertyDevices)
    }

    /// The output selected in System Settings ▸ Sound. (Not the *system* output used for alert sounds, which is separate.)
    static func readDefaultOutputDevice() throws -> AudioDeviceID {
        try AudioObjectID.system.read(kAudioHardwarePropertyDefaultOutputDevice)
    }

    /// The input selected in System Settings ▸ Sound ▸ Input: the microphone most apps record from.
    static func readDefaultInputDevice() throws -> AudioDeviceID {
        try AudioObjectID.system.read(kAudioHardwarePropertyDefaultInputDevice)
    }

    /// The device's *current* runtime ID for a UID, or nil if no such device is connected.
    /// The UID is the stable identity; the ID can change when a device reconnects, so always resolve again right
    /// before using it.
    static func deviceID(forUID uid: String) throws -> AudioDeviceID? {
        let id: AudioDeviceID = try AudioObjectID.system.read(
            kAudioHardwarePropertyTranslateUIDToDevice, qualifier: uid as CFString
        )
        return id.isValid ? id : nil
    }

    // MARK: Per device

    /// Stable identifier, e.g. "BuiltInSpeakerDevice". Survives reconnects and reboots. This is what we persist.
    func readDeviceUID() throws -> String {
        try readString(kAudioDevicePropertyDeviceUID)
    }

    /// Human-readable name, e.g. "MacBook Pro Speakers".
    func readName() throws -> String {
        try readString(kAudioObjectPropertyName)
    }

    /// How the device is connected: a four-character code such as 'bltn' (built-in), 'usb ', 'blue' (Bluetooth).
    func readTransportType() throws -> UInt32 {
        try read(kAudioDevicePropertyTransportType)
    }

    /// The object's class. Aggregate devices (including the ones we create) report `kAudioAggregateDeviceClassID`.
    func readClassID() throws -> AudioClassID {
        try read(kAudioObjectPropertyClass)
    }

    /// Drivers set this on maintenance/utility devices that shouldn't appear in pickers. System Settings respects it too.
    /// Not every device has the property, so a missing one means "not hidden".
    func readIsHidden() -> Bool {
        guard has(kAudioDevicePropertyIsHidden) else { return false }
        return (try? readBool(kAudioDevicePropertyIsHidden)) ?? false
    }

    /// The device's streams in one direction. A device is an *output* device exactly when it has output streams.
    /// (The EarPods have both: an output stream for the earbuds and an input stream for the mic.)
    func readStreams(scope: AudioScope) throws -> [AudioStreamID] {
        try readArray(kAudioDevicePropertyStreams, scope: scope)
    }

    /// Polls `DeviceIsAlive` until true or until the timeout. Used right after creating an aggregate device.
    ///
    /// Between polls it runs the current thread's run loop for 10 ms, so HAL notifications can be delivered while we
    /// wait, allowing aggregates to finish setting up.
    /// Caveat: when called on the main thread, other UI events can run during the wait.
    func waitUntilAlive(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if (try? readBool(kAudioDevicePropertyDeviceIsAlive)) == true { return true }
            CFRunLoopRunInMode(.defaultMode, 0.01, false)
        } while Date() < deadline
        return false
    }

    /// The output channel pair the user (or driver) designated for stereo, as **0-based** indexes into the device's
    /// interleaved output frame. The HAL reports 1-based channel numbers (`[1, 2]` for ordinary stereo).
    /// Falls back to (0, 1) if the property is missing or malformed.
    ///
    /// This lets stereo land on the right outputs of multichannel interfaces instead of always channels 1–2.
    func readPreferredStereoChannels() -> (left: Int, right: Int) {
        guard let channels: [UInt32] = try? readArray(kAudioDevicePropertyPreferredChannelsForStereo, scope: .output),
              channels.count >= 2, channels[0] >= 1, channels[1] >= 1
        else { return (0, 1) }
        return (Int(channels[0]) - 1, Int(channels[1]) - 1)
    }

    /// Total channels across the device's streams in one direction (output: 2 for the speakers and the EarPods;
    /// input: 1 for the EarPods' mic, often 3 for the MacBook's microphone array).
    /// Each stream reports its format as an `AudioStreamBasicDescription`; we sum `mChannelsPerFrame`.
    func readChannelCount(scope: AudioScope) throws -> Int {
        try readStreams(scope: scope).reduce(0) { total, stream in
            let format: AudioStreamBasicDescription = try stream.read(kAudioStreamPropertyVirtualFormat)
            return total + Int(format.mChannelsPerFrame)
        }
    }
}
