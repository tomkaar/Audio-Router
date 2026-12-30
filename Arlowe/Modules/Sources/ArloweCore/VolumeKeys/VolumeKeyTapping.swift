/// One volume key event, decoded. Key down and key up both arrive; holding a key repeats the key down.
public struct VolumeKeyPress: Equatable, Sendable {
    public let key: VolumeKey
    public let isDown: Bool
    public let isRepeat: Bool
    /// ⌥⇧ held: quarter steps (1/64), as macOS does.
    public let fine: Bool

    public init(key: VolumeKey, isDown: Bool, isRepeat: Bool = false, fine: Bool = false) {
        self.key = key
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.fine = fine
    }
}

/// Takes the volume keys away from macOS while running. A protocol so tests use a fake: a test must never install a
/// real tap (it would take the keys of whoever runs the tests).
@MainActor
public protocol VolumeKeyTapping: AnyObject {
    /// Called for every volume key event while running. Return true to take the event (macOS never sees it), false
    /// to let it through.
    var handler: (@MainActor (VolumeKeyPress) -> Bool)? { get set }
    var isRunning: Bool { get }
    /// Installs the tap. Returns false if macOS refused (no Accessibility, or a stale grant). Idempotent.
    func start() -> Bool
    /// Removes the tap: the keys go to macOS again. Idempotent.
    func stop()
}
