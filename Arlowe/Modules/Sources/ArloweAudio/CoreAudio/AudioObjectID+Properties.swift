import CoreAudio

// Typed wrappers around the HAL's property API (AudioObjectGetPropertyData and friends).
//
// Every HAL object (the system, devices, streams, processes, taps) is an `AudioObjectID` (a `UInt32`). A property is
// looked up by an address made of three parts:
//   selector: which property, a four-character code such as 'dev#' (device list) or 'uid ' (device UID)
//   scope:    global / input / output. A device with a mic has streams in both input and output scope.
//   element:  almost always "main"; per-channel properties use the channel number.
//
// All of this is free of state and runs on any thread, but NOT on the real-time audio thread: each call is an IPC
// round trip to coreaudiod and takes locks.

extension AudioObjectID {
    /// The root object. Holds the device list, default devices and process list. Always exists.
    static let system = AudioObjectID(kAudioObjectSystemObject)
    /// "No object". The HAL returns this, for example, when a UID lookup finds nothing.
    static let unknown = AudioObjectID(kAudioObjectUnknown)

    var isValid: Bool { self != Self.unknown }
}

/// Swift-friendly names for the three property scopes.
public enum AudioScope: Sendable {
    case global, input, output

    var rawValue: AudioObjectPropertyScope {
        switch self {
        case .global: kAudioObjectPropertyScopeGlobal
        case .input: kAudioObjectPropertyScopeInput
        case .output: kAudioObjectPropertyScopeOutput
        }
    }
}

extension AudioObjectPropertyAddress {
    init(_ selector: AudioObjectPropertySelector, scope: AudioScope = .global) {
        self.init(mSelector: selector, mScope: scope.rawValue, mElement: kAudioObjectPropertyElementMain)
    }
}

// MARK: - Reading

extension AudioObjectID {
    /// Does this object have the property at all? (Asking for a property an object doesn't have fails with 'who?'.)
    func has(_ selector: AudioObjectPropertySelector, scope: AudioScope = .global) -> Bool {
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        return AudioObjectHasProperty(self, &address)
    }

    /// Reads a fixed-size value: an ID, a `UInt32` flag or code, a `Float64` sample rate, a struct…
    ///
    /// `BitwiseCopyable` means "plain bytes, no references", which is what makes it safe for CoreAudio to write
    /// the value straight into memory we hand it. We give it uninitialized temporary memory, so callers don't have to
    /// invent a placeholder value.
    func read<T: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioScope = .global,
        as type: T.Type = T.self
    ) throws -> T {
        try read(selector, scope: scope, qualifierSize: 0, qualifier: nil)
    }

    /// Reads a fixed-size value from a property that needs an input ("qualifier").
    /// Example: `kAudioHardwarePropertyTranslateUIDToDevice` takes a UID (a CFString) and returns the device's
    /// *current* `AudioDeviceID`, or `.unknown` if no such device is connected.
    func read<T: BitwiseCopyable, Q>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioScope = .global,
        qualifier: Q,
        as type: T.Type = T.self
    ) throws -> T {
        var qualifier = qualifier
        return try withUnsafePointer(to: &qualifier) { qualifierPointer in
            try read(selector, scope: scope, qualifierSize: UInt32(MemoryLayout<Q>.size), qualifier: qualifierPointer)
        }
    }

    /// CoreAudio booleans are `UInt32` (0 / non-zero). Reading one into a 1-byte Swift `Bool` fails with a size error.
    func readBool(_ selector: AudioObjectPropertySelector, scope: AudioScope = .global) throws -> Bool {
        try read(selector, scope: scope, as: UInt32.self) != 0
    }

    /// Reads a CFString property (UID, name, bundle ID…).
    ///
    /// Ownership: the HAL hands back a string *we* must release (+1 retained; see AudioHardwareBase.h). Reading it
    /// into an `Unmanaged` slot and calling `takeRetainedValue()` hands that retain to Swift, which releases it later.
    /// A plain `CFString` variable here would leak on every call.
    func readString(_ selector: AudioObjectPropertySelector, scope: AudioScope = .global) throws -> String {
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(self, &address, 0, nil, &size, pointer)
        }
        try CoreAudioError.check(status, "read", selector: selector, objectID: self)
        guard let value else {
            throw CoreAudioError(status: kAudioHardwareUnspecifiedError, operation: "read (nil string)",
                                 selector: selector, objectID: self)
        }
        return value.takeRetainedValue() as String
    }

    /// Reads a variable-length array (device list, process list, stream list…).
    ///
    /// It takes two calls (size, then data), and the list can change between them, e.g. when a device is unplugged
    /// at that moment. We trust the byte count the *second* call reports, and retry once if the HAL rejected our
    /// buffer size.
    func readArray<T: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioScope = .global,
        as type: T.Type = T.self
    ) throws -> [T] {
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        var attemptsLeft = 2

        while true {
            attemptsLeft -= 1
            var byteCount: UInt32 = 0
            try CoreAudioError.check(
                AudioObjectGetPropertyDataSize(self, &address, 0, nil, &byteCount),
                "read size of", selector: selector, objectID: self
            )
            let capacity = Int(byteCount) / MemoryLayout<T>.stride
            guard capacity > 0 else { return [] }

            var status: OSStatus = noErr
            let items = [T](unsafeUninitializedCapacity: capacity) { buffer, initializedCount in
                var ioByteCount = byteCount
                status = AudioObjectGetPropertyData(self, &address, 0, nil, &ioByteCount, buffer.baseAddress!)
                // On success the HAL tells us how many bytes it actually wrote (possibly fewer than we asked for).
                initializedCount = status == noErr ? Int(ioByteCount) / MemoryLayout<T>.stride : 0
            }

            if status == kAudioHardwareBadPropertySizeError, attemptsLeft > 0 { continue }
            try CoreAudioError.check(status, "read", selector: selector, objectID: self)
            return items
        }
    }

    // MARK: Private

    /// The one place that calls AudioObjectGetPropertyData for fixed-size values.
    private func read<T: BitwiseCopyable>(
        _ selector: AudioObjectPropertySelector,
        scope: AudioScope,
        qualifierSize: UInt32,
        qualifier: UnsafeRawPointer?
    ) throws -> T {
        // Inference trap: in `let pid: pid_t = (try? x.read(sel)) ?? -1`, Swift may pick T = `pid_t?` (try? flattens
        // the double optional), so we'd ask the HAL for 5 bytes. The size check below would throw, and `try?` would
        // hide that. Catch it loudly in debug builds; at the call site, pass `as: pid_t.self`.
        assert(!(T.self is any OptionalMarker.Type),
               "read<T> was inferred as an Optional (\(T.self)); pass `as:` explicitly")
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        return try withUnsafeTemporaryAllocation(of: T.self, capacity: 1) { buffer in
            let expectedSize = UInt32(MemoryLayout<T>.size)
            var size = expectedSize
            try CoreAudioError.check(
                AudioObjectGetPropertyData(self, &address, qualifierSize, qualifier, &size, buffer.baseAddress!),
                "read", selector: selector, objectID: self
            )
            // If the HAL wrote fewer bytes than T needs, part of the value is garbage. Treat it as a type mistake.
            guard size == expectedSize else {
                throw CoreAudioError(status: kAudioHardwareBadPropertySizeError,
                                     operation: "read (got \(size) bytes, expected \(expectedSize))",
                                     selector: selector, objectID: self)
            }
            return UnsafeRawPointer(buffer.baseAddress!).load(as: T.self)
        }
    }
}

// MARK: - Writing

extension AudioObjectID {
    /// Can this property be changed? A device can have a volume property it doesn't let you set (a fixed-level output).
    func isSettable(_ selector: AudioObjectPropertySelector, scope: AudioScope = .global) -> Bool {
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(self, &address, &settable) == noErr && settable.boolValue
    }

    /// Writes a fixed-size value. The type must be exactly what the property holds (`Float32` for a volume,
    /// `UInt32` for a CoreAudio boolean): the HAL checks the size and refuses anything else.
    func write<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, scope: AudioScope = .global, value: T) throws {
        var address = AudioObjectPropertyAddress(selector, scope: scope)
        var value = value
        try CoreAudioError.check(
            AudioObjectSetPropertyData(self, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value),
            "write", selector: selector, objectID: self
        )
    }
}

/// Lets `read<T>` detect "T is some Optional" at runtime (Swift has no public protocol for that).
protocol OptionalMarker {}
extension Optional: OptionalMarker {}
