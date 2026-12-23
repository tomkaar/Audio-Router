import AppKit
import Observation

/// "System Audio Recording" permission (TCC service `kTCCServiceAudioCapture`), which process taps need.
///
/// There is no public API to *check* this permission, so we call two private functions in TCC.framework:
///   TCCAccessPreflight: read the status without prompting
///   TCCAccessRequest:   show the system prompt (only ever shown once per app; after a denial the user must change it
///                       in System Settings)
/// They are loaded at runtime with dlopen/dlsym. If a future macOS removes them, status becomes `.unknown` and the
/// first tap creation (step 1.4) triggers the prompt by itself instead.
enum AudioCapturePermissionStatus: String, Sendable {
    case granted
    case denied
    /// Never asked. The only state in which `request` actually shows a prompt.
    case notDetermined
    /// The private API isn't available, or returned something we don't recognise.
    case unknown

    /// Maps TCCAccessPreflight's result: 0 = granted, 1 = denied, 2 = not determined.
    init(preflightResult: Int32?) {
        switch preflightResult {
        case 0: self = .granted
        case 1: self = .denied
        case 2: self = .notDetermined
        default: self = .unknown
        }
    }
}

@MainActor
@Observable
final class AudioCapturePermission {
    private(set) var status: AudioCapturePermissionStatus = .unknown
    /// The raw preflight value, shown in the menu. Handy while learning what the private API returns.
    private(set) var lastPreflightResult: Int32?

    private let tcc = TCCFunctions.shared
    private let preflight: @MainActor () -> Int32?

    /// - Parameter preflight: where the raw status comes from. TCC by default; tests pass a fixed value.
    init(preflight: @escaping @MainActor () -> Int32? = {
        TCCFunctions.shared.preflight?(TCCFunctions.audioCaptureService, nil)
    }) {
        self.preflight = preflight
        refresh()
    }

    /// Re-read the status without prompting. Called at launch, whenever the menu opens, and every few seconds by
    /// AppModel: the user may have flipped the switch in System Settings in the meantime (TCC sends no notification).
    ///
    /// Assigns only on change: `@Observable` notifies on every assignment, even of an equal value, and the Router
    /// reconciles on every notification.
    func refresh() {
        let result = preflight()
        guard result != lastPreflightResult else { return }
        lastPreflightResult = result
        let newStatus = AudioCapturePermissionStatus(preflightResult: result)
        if newStatus != status {
            Log.permission.info("""
                Audio capture permission: \(newStatus.rawValue, privacy: .public) \
                (preflight=\(result.map(String.init) ?? "unavailable", privacy: .public))
                """)
            status = newStatus
        }
    }

    /// Shows the system prompt if we've never asked. Does nothing otherwise.
    func requestIfNeeded() {
        refresh()
        guard status == .notDetermined, let request = tcc.request else { return }

        Log.permission.info("Requesting audio capture permission")
        // The callback arrives on an arbitrary TCC queue, so hop back to the main actor before touching state.
        request(TCCFunctions.audioCaptureService, nil) { granted in
            Task { @MainActor [weak self] in
                Log.permission.info("Permission prompt answered: granted=\(granted, privacy: .public)")
                self?.refresh()  // Re-read rather than trusting `granted`, so the status always comes from preflight.
            }
        }
    }

    /// Opens System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording. Apps that only capture audio are
    /// listed in that pane's "System Audio Recording Only" section.
    static func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}

// MARK: - Private TCC functions

/// The two private functions, resolved once at runtime.
///
/// C signatures (from reverse-engineered headers; this is not public API):
///   int  TCCAccessPreflight(CFStringRef service, CFDictionaryRef options);
///   void TCCAccessRequest(CFStringRef service, CFDictionaryRef options, void (^callback)(Bool granted));
/// The return value is a C `int` (32-bit), so it's `Int32` here.
/// The callback is an Objective-C *block*, hence `@convention(block)`.
struct TCCFunctions: @unchecked Sendable {
    // @unchecked Sendable: two immutable C function pointers, safe to share between threads.
    typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    let preflight: Preflight?
    let request: Request?

    static var audioCaptureService: CFString { "kTCCServiceAudioCapture" as CFString }

    static let shared = TCCFunctions.load()

    private static func load() -> TCCFunctions {
        // dlopen of an already-loaded system framework just returns a handle to it. We never dlclose.
        let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
        func symbol<F>(_ name: String, as type: F.Type) -> F? {
            guard let handle, let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: F.self)
        }
        let functions = TCCFunctions(
            preflight: symbol("TCCAccessPreflight", as: Preflight.self),
            request: symbol("TCCAccessRequest", as: Request.self)
        )
        if functions.preflight == nil || functions.request == nil {
            Log.permission.error("TCC private functions unavailable; permission status will be 'unknown'")
        }
        return functions
    }
}
