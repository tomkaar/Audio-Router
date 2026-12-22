import Foundation
import Testing
@testable import ArloAudioRouter

/// The test bundle is *hosted* by the app (TEST_HOST), so `Bundle.main` is ArloAudioRouter.app.
/// This proves the test target loads into the real app, which later tests rely on via `@testable import`.
struct SmokeTests {
    @Test func runsInsideTheAppBundle() {
        #expect(Bundle.main.bundleIdentifier == "com.tommyk.ArloAudioRouter")
    }

    @Test func hasAVersion() {
        #expect(ArloAudioRouterApp.version != "?")
    }
}
