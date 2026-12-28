import Darwin
import Foundation

/// Watches `settings.json` for changes and emits events on an `AsyncStream`. Used by the MCP server to pick up
/// tier flips live (Phase 16.10). Works whether the App is running or not: the App writes to the same file.
///
/// Implementation detail: the App writes atomically (write to a temp file + rename), which invalidates any
/// `kqueue` fd held on the old inode — and chaining `delete` → re-attach breaks on fast successive replaces
/// because the new-fd event source sometimes misses the next `.delete`. We sidestep that by watching the
/// **parent directory** instead: its inode never changes, and every atomic replace lands in it as a `.write`
/// event. On each tick we re-read `settings.json` and let the subscriber decide whether anything moved.
struct MCPSettingsWatcher: Sendable {
    let url: URL

    /// The first event arrives once the directory watch is registered. Later events signal that settings should
    /// be read again. If the watcher cannot open the directory, the stream finishes.
    func stream() -> AsyncStream<Event> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let state = WatcherState(url: url, continuation: continuation)
            continuation.onTermination = { _ in state.stop() }
            state.start()
        }
    }

    enum Event: Sendable { case changed }
}

/// Reference-counted driver behind the watcher. `MCPSettingsWatcher` is a value type so it can be stored in a
/// let, but the dispatch sources are reference-y and benefit from a stable identity with a stop hook.
private final class WatcherState: @unchecked Sendable {
    let url: URL
    let continuation: AsyncStream<MCPSettingsWatcher.Event>.Continuation
    private let queue = DispatchQueue(label: "arlowe.mcp.settings-watcher")
    private var source: DispatchSourceFileSystemObject?
    private var stopped = false
    private let lock = NSLock()

    init(url: URL, continuation: AsyncStream<MCPSettingsWatcher.Event>.Continuation) {
        self.url = url
        self.continuation = continuation
    }

    func start() {
        queue.async { [weak self] in self?.reattach() }
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        if stopped { return }
        stopped = true
        source?.cancel()
        source = nil
    }

    /// Opens the settings-file's parent directory and installs a DispatchSource listening for `.write` (fires on
    /// every create, delete, or rename inside the dir). Subscribers re-read `settings.json` on each tick: the
    /// watcher doesn't try to tell them whether the file still exists.
    private func reattach() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        source?.cancel()
        source = nil

        let dirPath = url.deletingLastPathComponent().path
        let fd = open(dirPath, O_EVTONLY | O_CLOEXEC)
        MCPLog.debug("settings watcher attach: open(\(dirPath)) → fd \(fd)")
        guard fd >= 0 else {
            lock.unlock()
            continuation.finish()
            return
        }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .revoke],
            queue: queue
        )
        s.setRegistrationHandler { [continuation] in
            continuation.yield(.changed)
        }
        s.setEventHandler { [weak self] in
            guard let self else { return }
            if s.data.intersection([.delete, .rename, .revoke]).isEmpty {
                self.continuation.yield(.changed)
            } else {
                self.reattach()
            }
        }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
        lock.unlock()
    }
}
