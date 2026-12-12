/// The three volume keys (F10/F11/F12, or the speaker keys on the Touch Bar / external keyboards).
enum VolumeKey: Sendable, CustomStringConvertible {
    case up, down, mute

    /// Steps on the scale, as macOS has them: 16 per press, 64 with ⌥⇧ held ("fine" steps).
    static let steps = 16
    static let fineSteps = 64

    /// What one press does to a device at `current`, like macOS does it on the default output:
    ///
    /// - up/down: to the next step in that direction, so a level that's between steps (set by a slider) lands on the
    ///   step grid instead of staying off it. Also unmutes, like the macOS keys (and Raycast's volume actions).
    /// - mute: toggles.
    ///
    /// nil if the device can't do it (no volume control, or no mute): the caller then leaves the key to macOS.
    func change(for current: DeviceVolume, fine: Bool) -> Change? {
        switch self {
        case .mute:
            guard let muted = current.muted else { return nil }
            return Change(volume: nil, muted: !muted)
        case .up, .down:
            guard let volume = current.volume else { return nil }
            let next = Self.step(volume, up: self == .up, steps: fine ? Self.fineSteps : Self.steps)
            // Unmute only a device that's muted (and can mute): nothing to send otherwise.
            return Change(volume: next, muted: current.muted == true ? false : nil)
        }
    }

    /// The next multiple of `1/steps` above or below `volume`, within 0…1. The small tolerance treats a level that's
    /// a hair off a step (Float32 storage: 0.75 reads back as 0.7500001) as being on it, so a press never "moves"
    /// by almost nothing.
    static func step(_ volume: Double, up: Bool, steps: Int) -> Double {
        let n = Double(steps)
        let position = volume * n
        let tolerance = 0.001
        let next = up ? (position + tolerance).rounded(.down) + 1 : (position - tolerance).rounded(.up) - 1
        return min(max(next, 0), n) / n
    }

    /// What to send to the device: nil fields stay as they are.
    struct Change: Equatable, Sendable {
        var volume: Double?
        var muted: Bool?
    }

    var description: String {
        switch self {
        case .up: "volume up"
        case .down: "volume down"
        case .mute: "mute"
        }
    }
}

extension DeviceVolumeControl {
    /// Presses `key` on this device: works out the change and applies it.
    /// - Returns: the change made, or nil if the device can't do it (not connected, or no such control).
    @discardableResult
    func press(_ key: VolumeKey, fine: Bool = false) throws(DeviceVolumeError) -> VolumeKey.Change? {
        guard let current, let change = key.change(for: current, fine: fine) else { return nil }
        // Volume first, then unmute: unmuting first would play a moment at the old level.
        if let volume = change.volume { try setVolume(volume) }
        if let muted = change.muted { try setMuted(muted) }
        return change
    }
}
