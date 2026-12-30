import CoreAudio

// Reads on HAL *process objects* (macOS 14.2+), on top of the generic helpers in AudioObjectID+Properties.swift.
//
// A process object is the HAL's record of one client process: any process that has opened an audio connection
// (to play, record, or just to ask about devices) gets one. That's why the list is much longer than "apps making
// sound": Finder, Dock and many system services are in it too. Process objects are also what an object tap
// (`CATapDescription(stereoMixdownOfProcesses:)`) takes, which is why the Router needs their IDs for Safari.

extension AudioObjectID {
    /// Every process object the HAL knows about right now.
    static func readProcessObjectList() throws -> [AudioObjectID] {
        try AudioObjectID.system.readArray(kAudioHardwarePropertyProcessObjectList)
    }

    /// The Unix PID behind a process object. Explicit `as: pid_t.self`, see the Optional trap in step 2.2.
    func readProcessPID() throws -> pid_t {
        try read(kAudioProcessPropertyPID, as: pid_t.self)
    }

    /// The process's *own* bundle ID, e.g. `com.apple.WebKit.GPU` for Safari's GPU process. nil for processes
    /// without a bundle (command-line tools like `afplay`), which the HAL reports as an empty string.
    func readProcessBundleID() throws -> String? {
        let bundleID = try readString(kAudioProcessPropertyBundleID)
        return bundleID.isEmpty ? nil : bundleID
    }

    /// Is the process sending audio to an output right now? (`IsRunning` would also count recording; the separate
    /// `IsRunningOutput` is the "playing" flag.) Read it, but don't listen on it: its listener never fires. Listen on
    /// `kAudioProcessPropertyIsRunning` instead (see ProcessMonitor).
    func readProcessIsRunningOutput() throws -> Bool {
        try readBool(kAudioProcessPropertyIsRunningOutput)
    }
}
