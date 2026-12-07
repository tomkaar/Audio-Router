import Darwin

/// Kernel-level process lookups. Used by ProcessMonitor (step 2.5) to attribute audio processes to apps.
///
/// Why "responsible" matters (spike 1.5d): apps often play audio from helper processes. Chrome uses
/// `com.google.Chrome.helper`; Safari uses a shared `com.apple.WebKit.GPU` process, and Raycast has one too. macOS
/// records which app is *responsible* for each helper, which is how we tell Safari's GPU process apart from
/// Raycast's.
enum ProcessLookup {
    /// Short process name from the kernel (`proc_name`), e.g. "Google Chrome Helper". nil if the process is gone or
    /// the name isn't readable.
    static func name(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// The PID macOS holds responsible for `pid`, e.g. Safari (28000) for its WebKit GPU process (28022).
    /// Returns `pid` itself for ordinary apps, or when the lookup isn't available.
    ///
    /// Uses the private `responsibility_get_pid_responsible_for_pid` (in libquarantine, always loaded), found with
    /// `dlsym(RTLD_DEFAULT, …)`, the same technique as the TCC functions.
    static func responsiblePID(for pid: pid_t) -> pid_t {
        guard let lookup = responsibilityFunction else { return pid }
        let responsible = lookup(pid)
        return responsible > 0 ? responsible : pid
    }

    private typealias ResponsibilityFunction = @convention(c) (pid_t) -> pid_t

    /// `RTLD_DEFAULT` is the C macro `((void *) -2)`: "search every loaded image". Swift can't import that macro,
    /// so we build the same pointer value.
    private static let responsibilityFunction: ResponsibilityFunction? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: ResponsibilityFunction.self)
    }()
}
