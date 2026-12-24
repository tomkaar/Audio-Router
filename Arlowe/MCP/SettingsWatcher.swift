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

    /// Start watching. The returned stream yields `.changed` every time the file is written or replaced; it
    /// finishes when the task hosting it is cancelled. Reading the current settings is the subscriber's job: this
    /// stream is a tick, not a payload.
    func stream() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let state = WatcherState(url: url, continuation: continuation)
            state.start()
            // Hold the state alive for the lifetime of the stream: the dispatch sources only capture `self`
            // weakly, and continuation.onTermination is the only hook that matches the stream's lifetime.
            continuation.onTermination = { _ in state.stop() }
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
    private var fd: Int32 = -1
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
        if fd >= 0 { close(fd); fd = -1 }
    }

    /// Opens the settings-file's parent directory and installs a DispatchSource listening for `.write` (fires on
    /// every create, delete, or rename inside the dir). Subscribers re-read `settings.json` on each tick: the
    /// watcher doesn't try to tell them whether the file still exists.
    private func reattach() {
        lock.lock()
        if stopped { lock.unlock(); return }
        source?.cancel()
        source = nil
        if fd >= 0 { close(fd); fd = -1 }
        lock.unlock()

        let dirPath = url.deletingLastPathComponent().path
        fd = open(dirPath, O_EVTONLY)
        MCPLog.debug("settings watcher attach: open(\(dirPath)) → fd \(fd)")
        guard fd >= 0 else {
            // Parent dir doesn't exist yet — wait for it to show up.
            MCPLog.debug("settings watcher: parent dir missing, retry in 500ms")
            queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in self?.reattach() }
            return
        }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .revoke],
            queue: queue
        )
        s.setEventHandler { [weak self] in
            guard let self else { return }
            MCPLog.debug("settings watcher: event fired (raw=\(s.data.rawValue))")
            self.continuation.yield(.changed)
            // If the parent dir itself vanishes (unlikely), reattach from scratch.
            if !s.data.intersection([.delete, .rename, .revoke]).isEmpty {
                self.queue.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in self?.reattach() }
            }
        }
        s.setCancelHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            if self.fd >= 0 { close(self.fd); self.fd = -1 }
        }
        source = s
        s.resume()
    }
}
