import Foundation
import Observation

/// A release on GitHub that is newer than this app.
struct AvailableUpdate: Equatable, Sendable {
    /// "0.4.0": the release's tag without its "v".
    let version: String
    /// The release's page on GitHub, with its notes and the zip to download.
    let pageURL: URL
}

/// Asks GitHub whether a newer Arlo Audio Router has been released, and if so says so in the panel. It never downloads or
/// installs anything: the panel's notice opens the release page, and the user replaces the app themselves.
///
/// **When.** 10 seconds after launch (the network may not be up yet at login), then once a day while running, and
/// when the user picks Check for Updates Now in the ⋯ menu.
///
/// **What it sends.** One request to GitHub's public API for the repository's latest release: no account, no token,
/// nothing about the user. GitHub sees the Mac's IP address and the `User-Agent` (`ArloAudioRouter/0.3.0`). Unauthenticated
/// requests are limited to 60 an hour per IP address; one a day is far below that.
///
/// **Which releases.** GitHub's "latest release" is the newest one that is neither a draft nor a pre-release. Its tag
/// (`v0.4.0`, as the release workflow makes them) is compared with this app's version, number by number.
@MainActor
@Observable
final class UpdateChecker {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/tomkaar/Audio-Router/releases/latest")!

    /// The newest release, when it's newer than this app; nil when up to date or not checked yet.
    private(set) var available: AvailableUpdate?
    /// When the last check finished, successful or not.
    private(set) var lastChecked: Date?
    /// Why the last check failed; nil after a successful one.
    private(set) var lastError: String?
    private(set) var isChecking = false
    /// A version the user chose to skip: its notice stays away. A newer one shows again.
    private(set) var skippedVersion: String?

    /// What the panel's notice shows: an update that wasn't skipped.
    var notice: AvailableUpdate? {
        guard let available, available.version != skippedVersion else { return nil }
        return available
    }

    let currentVersion: String

    @ObservationIgnored private let fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var schedule: Task<Void, Never>?

    private static let skippedVersionKey = "skippedUpdateVersion"

    init(
        currentVersion: String = ArloAudioRouterApp.version,
        defaults: UserDefaults = .standard,
        fetch: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) {
        self.currentVersion = currentVersion
        self.defaults = defaults
        self.fetch = fetch
        skippedVersion = defaults.string(forKey: Self.skippedVersionKey)
    }

    /// Checks after `delay`, then every `interval`, until `stop()`. Does nothing if already started.
    func start(after delay: Duration = .seconds(10), every interval: Duration = .seconds(24 * 60 * 60)) {
        guard schedule == nil else { return }
        schedule = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while !Task.isCancelled {
                await self?.checkNow()
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        schedule?.cancel()
        schedule = nil
    }

    /// Asks GitHub now. A check already running makes this a no-op.
    ///
    /// `userInitiated`: the user picked Check for Updates Now. A skipped version is forgotten first, so the notice
    /// shows again: asking means they want to see what's there.
    func checkNow(userInitiated: Bool = false) async {
        if userInitiated, skippedVersion != nil {
            skippedVersion = nil
            defaults.removeObject(forKey: Self.skippedVersionKey)
        }
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            lastChecked = .now
        }

        var request = URLRequest(url: Self.latestReleaseURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ArloAudioRouter/\(currentVersion)", forHTTPHeaderField: "User-Agent")  // GitHub requires one

        do {
            let (data, response) = try await fetch(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw UpdateCheckError.http(status) }
            let update = try Self.update(fromLatestRelease: data, currentVersion: currentVersion)
            if update != available {
                available = update
                if let update {
                    Log.app.info("Update available: \(update.version, privacy: .public) (running \(self.currentVersion, privacy: .public))")
                }
            }
            lastError = nil
        } catch {
            lastError = String(describing: error)
            Log.app.error("Update check failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Hides the notice for `version` until an even newer one comes out. Remembered across restarts.
    func skip(_ version: String) {
        skippedVersion = version
        defaults.set(version, forKey: Self.skippedVersionKey)
    }

    // MARK: - Pure parts, tested

    /// The update in GitHub's "latest release" answer, if it's newer than `currentVersion`. Throws if the answer isn't
    /// a release; ignores drafts and pre-releases (GitHub doesn't return them as latest, but just in case), and a page
    /// address that isn't GitHub's (it's opened in the browser, so it must be what it says).
    nonisolated static func update(fromLatestRelease data: Data, currentVersion: String) throws -> AvailableUpdate? {
        struct Release: Decodable {
            let tag_name: String
            let html_url: URL
            let draft: Bool?
            let prerelease: Bool?
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.draft != true, release.prerelease != true,
              release.html_url.scheme == "https", release.html_url.host() == "github.com",
              isVersion(release.tag_name, newerThan: currentVersion)
        else { return nil }
        return AvailableUpdate(version: versionNumbers(release.tag_name).map(String.init).joined(separator: "."),
                               pageURL: release.html_url)
    }

    /// Whether `version` is newer than `current`, comparing number by number: 0.10.0 is newer than 0.9.0, and 1.2
    /// equals 1.2.0. A leading "v" and anything after a number ("-beta") are ignored.
    nonisolated static func isVersion(_ version: String, newerThan current: String) -> Bool {
        let a = versionNumbers(version), b = versionNumbers(current)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// "v1.2.3-beta" → [1, 2, 3]. Stops at the first part that doesn't start with a number.
    nonisolated static func versionNumbers(_ version: String) -> [Int] {
        let trimmed = version.hasPrefix("v") ? version.dropFirst() : Substring(version)
        var numbers: [Int] = []
        for part in trimmed.split(separator: ".") {
            guard let number = Int(part.prefix { $0.isNumber }) else { break }
            numbers.append(number)
        }
        return numbers
    }
}

enum UpdateCheckError: Error, CustomStringConvertible {
    case http(Int)

    var description: String {
        switch self {
        case .http(403), .http(429): "GitHub's rate limit was reached; trying again later"
        case .http(404): "no release found on GitHub"
        case .http(let status): "GitHub answered \(status)"
        }
    }
}
