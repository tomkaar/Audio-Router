import AppKit
import ArloweCore
import CoreGraphics

/// One volume key event, decoded. Key down and key up both arrive; holding a key repeats the key down.
struct VolumeKeyPress: Equatable, Sendable {
    let key: VolumeKey
    let isDown: Bool
    let isRepeat: Bool
    /// ⌥⇧ held: quarter steps (1/64), as macOS does.
    let fine: Bool

    /// Decodes a media key event, or nil for anything that isn't a volume key we should take.
    ///
    /// The volume keys don't arrive as key events. They're "system-defined" events (`NX_SYSDEFINED`, type 14) of
    /// subtype 8 (`NX_SUBTYPE_AUX_CONTROL_BUTTONS`), with everything packed into the event's `data1`
    /// (<IOKit/hidsystem/ev_keymap.h>):
    ///
    ///     bits 16–31  key type: NX_KEYTYPE_SOUND_UP = 0, SOUND_DOWN = 1, MUTE = 7 (others: brightness, play…)
    ///     bits 8–15   key state: 0x0A down, 0x0B up
    ///     bit 0       repeat (key held down)
    ///
    /// Modifiers: macOS gives some a meaning of their own, which we leave alone by returning nil:
    /// ⌥ alone opens Sound settings, ⌘ and ⌃ belong to whoever bound them. ⌥⇧ means fine steps; ⇧ alone (macOS:
    /// the feedback sound) counts as a plain press.
    init?(data1: Int, flags: CGEventFlags) {
        let key: VolumeKey
        switch (data1 >> 16) & 0xFFFF {
        case 0: key = .up
        case 1: key = .down
        case 7: key = .mute
        default: return nil
        }
        let state = (data1 >> 8) & 0xFF
        guard state == 0x0A || state == 0x0B else { return nil }

        if flags.contains(.maskCommand) || flags.contains(.maskControl) { return nil }
        let option = flags.contains(.maskAlternate)
        let shift = flags.contains(.maskShift)
        if option && !shift { return nil }

        self.init(key: key, isDown: state == 0x0A, isRepeat: data1 & 0x1 != 0, fine: option && shift)
    }

    init(key: VolumeKey, isDown: Bool, isRepeat: Bool = false, fine: Bool = false) {
        self.key = key
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.fine = fine
    }
}

/// Takes the volume keys away from macOS while running. A protocol so tests use a fake: a test must never install a
/// real tap (it would take the keys of whoever runs the tests).
@MainActor
protocol VolumeKeyTapping: AnyObject {
    /// Called for every volume key event while running. Return true to take the event (macOS never sees it), false
    /// to let it through.
    var handler: (@MainActor (VolumeKeyPress) -> Bool)? { get set }
    var isRunning: Bool { get }
    /// Installs the tap. Returns false if macOS refused (no Accessibility, or a stale grant). Idempotent.
    func start() -> Bool
    /// Removes the tap: the keys go to macOS again. Idempotent.
    func stop()
}

/// The real tap: a `CGEvent` tap on system-defined events.
///
/// - **Where:** `.cgSessionEventTap` (every event of this login session) at `.headInsertEventTap` (before other
///   session taps), `.defaultTap` (may change or drop events; `.listenOnly` couldn't take the keys). This is what
///   needs Accessibility.
/// - **Thread:** the tap's run loop source is on the main run loop, so the callback runs on the main thread and may
///   use the main actor (`assumeIsolated`). The callback has to be quick: macOS disables a tap that keeps an event
///   longer than about a second (`tapDisabledByTimeout`), and holds every key event of the session meanwhile.
///   Setting a device's volume takes about a millisecond.
/// - **Disabled taps:** macOS turns a tap off after a timeout, or on secure input (a password field). It then sends
///   a `tapDisabledBy…` pseudo-event, and we turn it straight back on.
@MainActor
final class CGEventVolumeKeyTap: VolumeKeyTapping {
    var handler: (@MainActor (VolumeKeyPress) -> Bool)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        // NX_SYSDEFINED = 14. CGEventType has no Swift case for it.
        let mask = CGEventMask(1 << 14)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: volumeKeyTapCallback,
            // Unretained: the tap doesn't keep us alive; `stop()` removes it before we go (AppModel.stop).
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Log.keys.error("CGEvent.tapCreate failed: no Accessibility, or a stale grant (remove and re-add Arlowe Audio Router in Accessibility settings)")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        Log.keys.info("Volume key tap started")
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        Log.keys.info("Volume key tap stopped")
    }

    /// Whether to take the event. Called on the main thread by the C callback.
    fileprivate func shouldTake(_ event: TapEvent) -> Bool {
        switch event {
        case .disabled(let reason):
            Log.keys.info("Volume key tap was disabled by macOS (\(reason, privacy: .public)); re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        case .press(let press):
            return handler?(press) ?? false
        case .other:
            return false
        }
    }
}

/// What the tap saw, decoded from the `CGEvent` before it reaches the main actor. A plain value: `CGEvent` isn't
/// Sendable, so Swift 6 won't let the event itself cross into `MainActor.assumeIsolated`.
private enum TapEvent: Sendable {
    /// macOS turned the tap off ("timeout" or "user input").
    case disabled(String)
    case press(VolumeKeyPress)
    /// Any other system-defined event (brightness, play/pause…): not ours.
    case other

    init(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout: self = .disabled("timeout")
        case .tapDisabledByUserInput: self = .disabled("user input")
        default:
            guard type.rawValue == 14,
                  let nsEvent = NSEvent(cgEvent: event),
                  nsEvent.subtype.rawValue == 8,  // NX_SUBTYPE_AUX_CONTROL_BUTTONS
                  let press = VolumeKeyPress(data1: nsEvent.data1, flags: event.flags)
            else { self = .other; return }
            self = .press(press)
        }
    }
}

/// The C callback the tap calls. A plain function, not a closure: C function pointers can't capture anything, so the
/// tap object comes back through `userInfo`.
///
/// Returning nil drops the event; returning it (unretained: we don't own it) lets it through.
private func volumeKeyTapCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<CGEventVolumeKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
    let decoded = TapEvent(type: type, event: event)
    let take = MainActor.assumeIsolated { tap.shouldTake(decoded) }
    return take ? nil : Unmanaged.passUnretained(event)
}
