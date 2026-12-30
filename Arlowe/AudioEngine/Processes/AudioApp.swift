import Darwin

/// The app a process belongs to, as the user sees it: "Safari", `com.apple.Safari`.
struct AppIdentity: Hashable, Sendable {
    let bundleID: String
    let name: String
}

/// One HAL process object, already resolved to the app it belongs to. Built by `ProcessMonitor` from CoreAudio and
/// the responsible-PID lookup; everything below works on plain values, so tests can make these up.
struct AudioProcess: Hashable, Sendable {
    /// CoreAudio's `AudioObjectID`.
    let objectID: UInt32
    let pid: pid_t
    /// The process's own bundle ID; nil for command-line tools.
    let bundleID: String?
    /// Kernel process name, for display when there's no bundle ID.
    let processName: String?
    let isPlaying: Bool
    /// The responsible app (Safari for its WebKit GPU process), or nil if it couldn't be worked out.
    let app: AppIdentity?

    /// Short label for menus and logs: the bundle ID, else the process name, else the PID.
    var label: String { bundleID ?? processName ?? "pid \(pid)" }
}

/// An app with everything the HAL attributes to it: its own process and its helpers.
///
/// The classification (spike 1.5d, decision 16 "hybrid taps") answers one question per helper process:
/// **can a bundle-ID tap catch it?**
///   - **Owned helper**: its bundle ID is inside the app's namespace, e.g. `com.google.Chrome.helper` for
///     `com.google.Chrome`. Only Chrome ships it, so adding the ID to Chrome's bundle tap is safe. The Router learns
///     these into `Rule.helperBundleIDs`.
///   - **Shared helper**: anything else attributed to the app, e.g. `com.apple.WebKit.GPU` (Safari *and* Raycast
///     each have one) or a command-line tool with no bundle ID at all. A bundle tap would catch every app's copy (or
///     nothing), so these get an object tap on the exact process objects instead.
struct AudioApp: Identifiable, Hashable, Sendable {
    enum Role: Hashable, Sendable {
        case main, ownedHelper, sharedHelper
    }

    struct Member: Hashable, Sendable {
        let process: AudioProcess
        let role: Role
    }

    let identity: AppIdentity
    /// Sorted by PID, so two snapshots of the same processes compare equal.
    let members: [Member]

    var id: String { identity.bundleID }
    var bundleID: String { identity.bundleID }
    var name: String { identity.name }

    /// Any of its processes (main or helper) is playing.
    var isPlaying: Bool { members.contains { $0.process.isPlaying } }

    /// Bundle IDs to add to the app's bundle tap. Sorted, unique (Chrome runs many helpers with the same ID).
    var ownedHelperBundleIDs: [String] {
        Array(Set(members.filter { $0.role == .ownedHelper }.compactMap(\.process.bundleID))).sorted()
    }

    /// Process objects for the app's object tap. Empty for most apps.
    var sharedHelperObjectIDs: [UInt32] {
        members.filter { $0.role == .sharedHelper }.map(\.process.objectID).sorted()
    }

    /// Helpers that are playing right now, for "Safari (via com.apple.WebKit.GPU)". Empty when the app plays itself.
    var playingVia: [String] {
        Array(Set(members.filter { $0.role != .main && $0.process.isPlaying }.map(\.process.label))).sorted()
    }

    // MARK: - Classification

    /// Groups processes into apps and classifies each one. Pure: same input, same output.
    ///
    /// - Processes with no app (nothing to attribute them to) are dropped: there's nothing a rule could name.
    /// - `excluding` drops processes whose own or app bundle ID is listed, i.e. Arlowe Audio Router itself. That covers both
    ///   our own process and, when run from Xcode, the case where Xcode is "responsible" for us.
    /// - Result sorted by name (then bundle ID), the order the menu and Raycast show.
    static func group(_ processes: [AudioProcess], excluding excluded: Set<String> = []) -> [AudioApp] {
        let excludedKeys = Set(excluded.map { $0.lowercased() })
        var byApp: [String: (identity: AppIdentity, members: [Member])] = [:]

        for process in processes {
            guard let app = process.app else { continue }
            if excludedKeys.contains(app.bundleID.lowercased()) { continue }
            if let own = process.bundleID, excludedKeys.contains(own.lowercased()) { continue }

            let key = app.bundleID.lowercased()
            let member = Member(process: process, role: role(of: process.bundleID, inApp: app.bundleID))
            byApp[key, default: (app, [])].members.append(member)
        }

        return byApp.values
            .map { AudioApp(identity: $0.identity, members: $0.members.sorted { $0.process.pid < $1.process.pid }) }
            .sorted { ($0.name.lowercased(), $0.bundleID) < ($1.name.lowercased(), $1.bundleID) }
    }

    /// The role of a process with bundle ID `processBundleID` inside the app `appBundleID`.
    ///
    /// Bundle IDs are case-insensitive, and the namespace check needs the dot: `com.google.ChromeX` is *not*
    /// Chrome's helper, `com.google.Chrome.helper` is.
    static func role(of processBundleID: String?, inApp appBundleID: String) -> Role {
        guard let own = processBundleID?.lowercased() else { return .sharedHelper }
        let app = appBundleID.lowercased()
        if own == app { return .main }
        if own.hasPrefix(app + ".") { return .ownedHelper }
        return .sharedHelper
    }
}
