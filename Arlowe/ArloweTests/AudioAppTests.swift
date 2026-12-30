import CoreAudio
import Testing
@testable import Arlowe
@testable import ArloweAudio
@testable import ArloweCore

// Made-up process lists modelled on what the spike saw (the spike notes (docs/spike-notes.md, in git history before 2026-12-23), 1.5d).

private let safari = AppIdentity(bundleID: "com.apple.Safari", name: "Safari")
private let raycast = AppIdentity(bundleID: "com.raycast.macos", name: "Raycast")
private let chrome = AppIdentity(bundleID: "com.google.Chrome", name: "Google Chrome")
private let terminal = AppIdentity(bundleID: "com.apple.Terminal", name: "Terminal")

private func process(
    _ objectID: AudioObjectID, pid: pid_t, _ bundleID: String?, app: AppIdentity?,
    playing: Bool = false, name: String? = nil
) -> AudioProcess {
    AudioProcess(objectID: objectID, pid: pid, bundleID: bundleID, processName: name, isPlaying: playing, app: app)
}

struct AudioAppRoleTests {
    @Test(arguments: [
        ("com.google.Chrome", AudioApp.Role.main),
        ("com.google.Chrome.helper", .ownedHelper),
        ("com.google.Chrome.helper.Renderer", .ownedHelper),
        ("COM.GOOGLE.CHROME.HELPER", .ownedHelper),   // bundle IDs are case-insensitive
        ("com.google.ChromeCanary", .sharedHelper),   // same prefix, but not inside Chrome's namespace
        ("com.apple.WebKit.GPU", .sharedHelper),
    ])
    func classifiesByBundleIDNamespace(bundleID: String, expected: AudioApp.Role) {
        #expect(AudioApp.role(of: bundleID, inApp: "com.google.Chrome") == expected)
    }

    @Test func aProcessWithoutBundleIDIsShared() {
        // e.g. `afplay` started from Terminal: a bundle tap can't name it, only an object tap can.
        #expect(AudioApp.role(of: nil, inApp: "com.apple.Terminal") == .sharedHelper)
    }
}

struct AudioAppGroupingTests {
    @Test func safariAndRaycastEachKeepTheirOwnWebKitGPUProcess() throws {
        // The spike's key case: two processes with the same bundle ID, told apart only by the responsible app.
        let apps = AudioApp.group([
            process(10, pid: 28000, "com.apple.Safari", app: safari),
            process(124, pid: 28022, "com.apple.WebKit.GPU", app: safari, playing: true),
            process(20, pid: 22465, "com.raycast.macos", app: raycast),
            process(130, pid: 22479, "com.apple.WebKit.GPU", app: raycast),
        ])

        let safariApp = try #require(apps.first { $0.bundleID == "com.apple.Safari" })
        #expect(safariApp.sharedHelperObjectIDs == [124])
        #expect(safariApp.ownedHelperBundleIDs.isEmpty)
        #expect(safariApp.isPlaying)
        #expect(safariApp.playingVia == ["com.apple.WebKit.GPU"])

        let raycastApp = try #require(apps.first { $0.bundleID == "com.raycast.macos" })
        #expect(raycastApp.sharedHelperObjectIDs == [130])
        #expect(!raycastApp.isPlaying)
    }

    @Test func chromeHelpersAreOwnedAndListedOnce() throws {
        let apps = AudioApp.group([
            process(30, pid: 500, "com.google.Chrome", app: chrome),
            process(31, pid: 501, "com.google.Chrome.helper", app: chrome, playing: true),
            process(32, pid: 502, "com.google.Chrome.helper", app: chrome),
            process(33, pid: 503, "com.google.Chrome.helper.Renderer", app: chrome),
        ])

        let chromeApp = try #require(apps.first)
        #expect(apps.count == 1)
        #expect(chromeApp.ownedHelperBundleIDs == ["com.google.Chrome.helper", "com.google.Chrome.helper.Renderer"])
        #expect(chromeApp.sharedHelperObjectIDs.isEmpty)
        #expect(chromeApp.playingVia == ["com.google.Chrome.helper"])
    }

    @Test func anAppPlayingItselfHasNoVia() throws {
        let apps = AudioApp.group([process(40, pid: 600, "com.apple.Music", app: AppIdentity(bundleID: "com.apple.Music", name: "Music"), playing: true)])
        let music = try #require(apps.first)
        #expect(music.isPlaying)
        #expect(music.playingVia.isEmpty)
        #expect(music.members.map(\.role) == [.main])
    }

    @Test func aToolWithoutBundleIDIsLabelledByItsName() throws {
        let apps = AudioApp.group([process(50, pid: 700, nil, app: terminal, playing: true, name: "afplay")])
        let terminalApp = try #require(apps.first)
        #expect(terminalApp.sharedHelperObjectIDs == [50])
        #expect(terminalApp.playingVia == ["afplay"])
    }

    @Test func processesWithoutAnAppAreDropped() {
        #expect(AudioApp.group([process(60, pid: 800, nil, app: nil, playing: true)]).isEmpty)
    }

    @Test func excludedBundleIDsAreDroppedAsProcessOrApp() {
        let us = AppIdentity(bundleID: "com.tommyk.Arlowe", name: "Arlowe")
        let xcode = AppIdentity(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        let apps = AudioApp.group([
            process(70, pid: 900, "com.tommyk.Arlowe", app: us),
            // Run from Xcode, Xcode is "responsible" for us: still excluded by our own bundle ID.
            process(71, pid: 901, "com.tommyk.Arlowe", app: xcode),
        ], excluding: ["com.tommyk.Arlowe"])
        #expect(apps.isEmpty)
    }

    @Test func resultIsSortedByNameAndStable() {
        let input = [
            process(124, pid: 28022, "com.apple.WebKit.GPU", app: safari),
            process(30, pid: 500, "com.google.Chrome", app: chrome),
            process(10, pid: 28000, "com.apple.Safari", app: safari),
        ]
        let apps = AudioApp.group(input)
        #expect(apps.map(\.name) == ["Google Chrome", "Safari"])
        // Same processes in another order → equal result, so the monitor doesn't publish no-op changes.
        #expect(AudioApp.group(input.reversed()) == apps)
        #expect(apps[1].members.map(\.process.pid) == [28000, 28022])
    }
}

@MainActor
struct CoreAudioProcessMonitorTests {
    @Test func startReadsTheProcessListAndExcludesItself() {
        let monitor = CoreAudioProcessMonitor()
        monitor.start()
        defer { monitor.stop() }

        #expect(monitor.isRunning)
        #expect(monitor.lastError == nil)
        // The test host is Arlowe: it's an audio client (the app's monitors talk to the HAL), but never listed.
        #expect(monitor.app(withBundleID: "com.tommyk.Arlowe") == nil)
        #expect(monitor.apps.allSatisfy { !$0.members.isEmpty })
    }

    @Test func stopStopsListening() {
        let monitor = CoreAudioProcessMonitor()
        monitor.start()
        monitor.stop()
        #expect(!monitor.isRunning)
    }

    @Test func ourOwnProcessObjectIsReadable() throws {
        // Ties the CoreAudio reads to something known: some process object must be us.
        let ours = try AudioObjectID.readProcessObjectList().filter { (try? $0.readProcessPID()) == getpid() }
        let objectID = try #require(ours.first)
        #expect(try objectID.readProcessBundleID() == "com.tommyk.Arlowe")
    }
}
