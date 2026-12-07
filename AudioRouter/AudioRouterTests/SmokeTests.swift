import Foundation
import Testing
@testable import AudioRouter

/// The test bundle is *hosted* by the app (TEST_HOST), so `Bundle.main` is AudioRouter.app.
/// This proves the test target loads into the real app, which later tests rely on via `@testable import`.
struct SmokeTests {
    @Test func runsInsideTheAppBundle() {
        #expect(Bundle.main.bundleIdentifier == "com.tommyk.AudioRouter")
    }

    @Test func hasAVersion() {
        #expect(AudioRouterApp.version != "?")
    }
}
