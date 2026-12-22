import CoreAudio
import Foundation

/// A registered CoreAudio property listener, as an object: creating it starts listening, and `cancel()` (or letting it
/// deinit) stops.
///
/// Why a token: to unregister, `AudioObjectRemovePropertyListenerBlock` needs the *exact same* object, address,
/// queue and block instance used to register.
/// Bundling all four here means a listener can't leak or be removed with the wrong block.
///
/// The handler gets no arguments on purpose. The HAL can merge several changes into one callback, so the only
/// correct response is "re-read the property", never "work out what changed from the callback".
///
/// Threading: the handler runs on `queue`. Monitors pass `.main` and use `MainActor.assumeIsolated` inside.
final class PropertyListener: @unchecked Sendable {
    // @unchecked Sendable: everything is immutable except `isCancelled`, which only changes under `lock`.
    private let objectID: AudioObjectID
    private let address: AudioObjectPropertyAddress
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock
    private let lock = NSLock()
    private var isCancelled = false

    init(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioScope = .global,
        queue: DispatchQueue,
        handler: @escaping @Sendable () -> Void
    ) throws {
        self.objectID = objectID
        self.address = AudioObjectPropertyAddress(selector, scope: scope)
        self.queue = queue
        self.block = { _, _ in handler() }

        var address = self.address
        let status = AudioObjectAddPropertyListenerBlock(objectID, &address, queue, block)
        if status != noErr {
            // Mark as cancelled so deinit doesn't try to remove a listener that was never added.
            isCancelled = true
            throw CoreAudioError(status: status, operation: "add listener for", selector: selector, objectID: objectID)
        }
    }

    /// Stops listening. Safe to call more than once.
    func cancel() {
        let shouldRemove = lock.withLock {
            defer { isCancelled = true }
            return !isCancelled
        }
        guard shouldRemove else { return }

        var address = self.address
        // The result is ignored: if the object is already gone (e.g. the device was unplugged), the HAL has dropped
        // the listener itself.
        _ = AudioObjectRemovePropertyListenerBlock(objectID, &address, queue, block)
    }

    deinit {
        cancel()
    }
}
