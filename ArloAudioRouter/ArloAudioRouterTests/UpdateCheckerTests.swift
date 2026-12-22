import Foundation
import Testing
@testable import ArloAudioRouter

/// The update check, with a fake GitHub: a test must never reach the real API (rate limits, and no network in CI).
@MainActor
struct UpdateCheckerTests {
    /// Its own defaults, so skipping a version here doesn't skip it in the real app.
    let defaults = UserDefaults(suiteName: "UpdateCheckerTests-\(UUID().uuidString)")!

    nonisolated private static func release(_ tag: String, draft: Bool = false, prerelease: Bool = false,
                                page: String? = nil) -> Data {
        let url = page ?? "https://github.com/tomkaar/Audio-Router/releases/tag/\(tag)"
        return Data("""
            {"tag_name": "\(tag)", "html_url": "\(url)", "draft": \(draft), "prerelease": \(prerelease), "assets": []}
            """.utf8)
    }

    private func checker(_ current: String, status: Int = 200, body: Data) -> UpdateChecker {
        UpdateChecker(currentVersion: current, defaults: defaults) { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (body, response)
        }
    }

    // MARK: - Versions

    @Test func versionComparison() {
        #expect(UpdateChecker.isVersion("v0.4.0", newerThan: "0.3.0"))
        #expect(UpdateChecker.isVersion("v0.10.0", newerThan: "0.9.0"))  // numbers, not text
        #expect(UpdateChecker.isVersion("1.0", newerThan: "0.9.9"))
        #expect(!UpdateChecker.isVersion("v0.3.0", newerThan: "0.3.0"))
        #expect(!UpdateChecker.isVersion("v1.2", newerThan: "1.2.0"))    // 1.2 is 1.2.0
        #expect(!UpdateChecker.isVersion("v0.2.9", newerThan: "0.3.0"))
    }

    @Test func versionNumbers() {
        #expect(UpdateChecker.versionNumbers("v1.2.3") == [1, 2, 3])
        #expect(UpdateChecker.versionNumbers("1.2.3-beta") == [1, 2, 3])
        #expect(UpdateChecker.versionNumbers("?") == [])
    }

    // MARK: - GitHub's answer

    @Test func newerReleaseIsAnUpdate() throws {
        let update = try UpdateChecker.update(fromLatestRelease: Self.release("v0.4.0"), currentVersion: "0.3.0")
        #expect(update == AvailableUpdate(version: "0.4.0",
                                          pageURL: URL(string: "https://github.com/tomkaar/Audio-Router/releases/tag/v0.4.0")!))
    }

    @Test func sameOrOlderReleaseIsNot() throws {
        #expect(try UpdateChecker.update(fromLatestRelease: Self.release("v0.3.0"), currentVersion: "0.3.0") == nil)
        #expect(try UpdateChecker.update(fromLatestRelease: Self.release("v0.2.0"), currentVersion: "0.3.0") == nil)
    }

    @Test func draftsAndPreReleasesAreIgnored() throws {
        #expect(try UpdateChecker.update(fromLatestRelease: Self.release("v0.4.0", draft: true), currentVersion: "0.3.0") == nil)
        #expect(try UpdateChecker.update(fromLatestRelease: Self.release("v0.4.0", prerelease: true), currentVersion: "0.3.0") == nil)
    }

    /// The page is opened in the browser: only GitHub's own, over https.
    @Test func pageOutsideGitHubIsIgnored() throws {
        #expect(try UpdateChecker.update(fromLatestRelease: Self.release("v0.4.0", page: "https://example.com/x"),
                                         currentVersion: "0.3.0") == nil)
        #expect(try UpdateChecker.update(fromLatestRelease: Self.release("v0.4.0", page: "http://github.com/x"),
                                         currentVersion: "0.3.0") == nil)
    }

    @Test func notAReleaseThrows() {
        #expect(throws: (any Error).self) {
            try UpdateChecker.update(fromLatestRelease: Data(#"{"message": "Not Found"}"#.utf8), currentVersion: "0.3.0")
        }
    }

    // MARK: - Checking

    @Test func checkFindsAnUpdate() async {
        let updates = checker("0.3.0", body: Self.release("v0.4.0"))
        await updates.checkNow()
        #expect(updates.notice?.version == "0.4.0")
        #expect(updates.lastError == nil)
        #expect(updates.lastChecked != nil)
    }

    @Test func upToDateHasNoNotice() async {
        let updates = checker("0.4.0", body: Self.release("v0.4.0"))
        await updates.checkNow()
        #expect(updates.available == nil)
        #expect(updates.notice == nil)
    }

    @Test func failureIsReportedAndKeepsNoNotice() async {
        let updates = checker("0.3.0", status: 403, body: Data())
        await updates.checkNow()
        #expect(updates.notice == nil)
        #expect(updates.lastError?.contains("rate limit") == true)
    }

    @Test func skippedVersionHidesTheNoticeUntilANewerOne() async {
        let updates = checker("0.3.0", body: Self.release("v0.4.0"))
        await updates.checkNow()
        updates.skip("0.4.0")
        #expect(updates.notice == nil)
        #expect(updates.available?.version == "0.4.0")  // still known, for the ⋯ menu

        // Remembered across restarts.
        #expect(checker("0.3.0", body: Data()).skippedVersion == "0.4.0")

        let later = checker("0.3.0", body: Self.release("v0.5.0"))
        await later.checkNow()
        #expect(later.notice?.version == "0.5.0")
    }

    /// Check for Updates Now brings a skipped version's notice back; the daily check doesn't.
    @Test func checkingByHandShowsASkippedVersionAgain() async {
        let updates = checker("0.3.0", body: Self.release("v0.4.0"))
        await updates.checkNow()
        updates.skip("0.4.0")
        await updates.checkNow()
        #expect(updates.notice == nil)

        await updates.checkNow(userInitiated: true)
        #expect(updates.notice?.version == "0.4.0")
        #expect(checker("0.3.0", body: Data()).skippedVersion == nil)  // forgotten across restarts too
    }

    @Test func requestIsTheLatestReleaseWithAUserAgent() async {
        nonisolated(unsafe) var sent: URLRequest?
        let updates = UpdateChecker(currentVersion: "0.3.0", defaults: defaults) { request in
            sent = request
            return (Self.release("v0.3.0"), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        await updates.checkNow()
        #expect(sent?.url == UpdateChecker.latestReleaseURL)
        #expect(sent?.value(forHTTPHeaderField: "User-Agent") == "ArloAudioRouter/0.3.0")
    }
}
