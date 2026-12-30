import Observation
@testable import Arlowe
@testable import ArloweCore

/// Test double for `DeviceMonitor`: a pretend Mac with built-in speakers and microphone, and EarPods (one device, both
/// directions). The speakers are the default output, the EarPods the default input. Tests change the lists to plug
/// devices in and out; the real defaults are never touched.
@MainActor
@Observable
final class FakeDeviceMonitor: DeviceMonitor {
    static let speakers = AudioDevice(uid: "BuiltInSpeakers", objectID: 1, name: "MacBook Pro Speakers",
                                      transport: .builtIn, outputChannels: 2)
    static let microphone = AudioDevice(uid: "BuiltInMicrophone", objectID: 2, name: "MacBook Pro Microphone",
                                        transport: .builtIn, outputChannels: 0, inputChannels: 1)
    /// A UID with the characters real ones have, so paths and JSON have to cope with them.
    static let earpods = AudioDevice(uid: "AppleUSBAudioEngine:Fake, Inc.:EarPods:1", objectID: 3, name: "EarPods",
                                     transport: .usb, outputChannels: 2, inputChannels: 1)

    var outputs = [earpods, speakers]
    var inputs = [earpods, microphone]
    var defaultOutputUID: String? = speakers.uid
    var defaultInputUID: String? = earpods.uid
    var lastError: String?
    private(set) var isRunning = false
    /// Every default that was set, in order: UIDs.
    private(set) var defaultOutputsSet: [String] = []
    private(set) var defaultInputsSet: [String] = []

    func start() { isRunning = true }
    func stop() { isRunning = false }

    func setDefaultOutput(_ device: AudioDevice) throws(DefaultOutputError) {
        defaultOutputsSet.append(device.uid)
        defaultOutputUID = device.uid
    }

    func setDefaultInput(_ device: AudioDevice) throws(DefaultInputError) {
        defaultInputsSet.append(device.uid)
        defaultInputUID = device.uid
    }
}

/// Test double for `ProcessMonitor`: no app has audio until a test puts one in `apps`.
@MainActor
@Observable
final class FakeProcessMonitor: ProcessMonitor {
    var apps: [AudioApp] = []
    var lastError: String?
    private(set) var isRunning = false

    func start() { isRunning = true }
    func stop() { isRunning = false }
}
