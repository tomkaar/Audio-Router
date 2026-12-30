/// Renders a four-character code, e.g. `kAudioDevicePropertyDeviceUID` (0x75696420) → "uid ".
public func fourCharCode(_ value: UInt32) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
    return String(decoding: bytes, as: UTF8.self)
}

/// True when all four bytes are printable ASCII, i.e. the value really is meant as a four-character code.
public func isPrintableFourCharCode(_ value: UInt32) -> Bool {
    [24, 16, 8, 0].allSatisfy { (0x20...0x7E).contains((value >> UInt32($0)) & 0xFF) }
}
