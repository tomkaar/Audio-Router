import Foundation
import Testing
@testable import Arlowe

/// The test bundle is *hosted* by the app (TEST_HOST), so `Bundle.main` is Arlowe.app.
/// This proves the test target loads into the real app, which later tests rely on via `@testable import`.
struct SmokeTests {
    @Test func runsInsideTheAppBundle() {
        #expect(Bundle.main.bundleIdentifier == "com.tommyk.Arlowe")
    }

    @Test func hasAVersion() {
        #expect(AppEnvironment.version != "?")
    }
}
