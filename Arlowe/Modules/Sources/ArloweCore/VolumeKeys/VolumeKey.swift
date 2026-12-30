/// The three volume keys (F10/F11/F12, or the speaker keys on the Touch Bar / external keyboards).
public enum VolumeKey: Sendable, CustomStringConvertible {
    case up, down, mute

    /// Steps on the scale, as macOS has them: 16 per press, 64 with ⌥⇧ held ("fine" steps).
    public static let steps = 16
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
            let next = Self.step(volume, up: self == .up, steps: Self.steps(fine: fine))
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

    static func steps(fine: Bool) -> Int { fine ? fineSteps : steps }

    /// What to send to the device: nil fields stay as they are.
    struct Change: Equatable, Sendable {
        var volume: Double?
        var muted: Bool?
    }

    public var description: String {
        switch self {
        case .up: "volume up"
        case .down: "volume down"
        case .mute: "mute"
        }
    }
}

extension DeviceVolumeControl {
    /// Presses `key` on this device: works out the change and applies it.
    ///
    /// A device keeps only levels of its own (steps in dB), and rounds what it's sent to the nearest one: the wired
    /// EarPods keep 0.1225 for 0.125. When that rounding lands back where the press started (or behind it), the press
    /// did nothing, and the next one would compute the same step and do nothing again: stuck. So it goes on to the
    /// following step until the level really moves, or the scale ends.
    ///
    /// - Returns: the change made (the volume last sent), or nil if the device can't do it (not connected, or no such
    ///   control).
    @discardableResult
    func press(_ key: VolumeKey, fine: Bool = false) throws(DeviceVolumeError) -> VolumeKey.Change? {
        guard let current, var change = key.change(for: current, fine: fine) else { return nil }
        // Volume first, then unmute: unmuting first would play a moment at the old level.
        if var volume = change.volume, let before = current.volume {
            let up = key == .up
            let end: Double = up ? 1 : 0
            try setVolume(volume)
            // `current` is re-read by the set: what the device really kept.
            while volume != end, let after = self.current?.volume, up ? after <= before : after >= before {
                volume = VolumeKey.step(volume, up: up, steps: VolumeKey.steps(fine: fine))
                try setVolume(volume)
            }
            change.volume = volume
        }
        if let muted = change.muted { try setMuted(muted) }
        return change
    }
}
