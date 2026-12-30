import ArloweCore
import CoreAudio

/// A failed CoreAudio call, with enough context to tell which one.
///
/// CoreAudio functions return an `OSStatus` (an `Int32`). Many of the HAL's error codes are four-character codes
/// packed into 32 bits, e.g. `kAudioHardwareBadObjectError` is `'!obj'`. Printed as a plain number they are hard to
/// read (560947818), so `description` decodes them: `read 'lnam' on object 0 failed: '!obj' (560947818)`.
struct CoreAudioError: Error, Equatable, CustomStringConvertible {
    let status: OSStatus
    /// What we were doing, e.g. "read", "read size of", "add listener for".
    let operation: String
    let selector: AudioObjectPropertySelector?
    let objectID: AudioObjectID?

    init(
        status: OSStatus,
        operation: String,
        selector: AudioObjectPropertySelector? = nil,
        objectID: AudioObjectID? = nil
    ) {
        self.status = status
        self.operation = operation
        self.selector = selector
        self.objectID = objectID
    }

    var description: String {
        var text = operation
        if let selector { text += " '\(fourCharCode(selector))'" }
        if let objectID { text += " on object \(objectID)" }
        return text + " failed: \(Self.describe(status))"
    }

    /// `'!obj' (560947818)` for four-character codes, plain `-50` otherwise.
    static func describe(_ status: OSStatus) -> String {
        let code = UInt32(bitPattern: status)
        return isPrintableFourCharCode(code) ? "'\(fourCharCode(code))' (\(status))" : "\(status)"
    }

    /// Throws unless `status == noErr`. Every helper funnels its OSStatus through here.
    static func check(
        _ status: OSStatus,
        _ operation: String,
        selector: AudioObjectPropertySelector? = nil,
        objectID: AudioObjectID? = nil
    ) throws {
        guard status == noErr else {
            throw CoreAudioError(status: status, operation: operation, selector: selector, objectID: objectID)
        }
    }
}
