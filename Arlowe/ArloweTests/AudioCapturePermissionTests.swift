import Testing
@testable import Arlowe
@testable import ArloweCore

struct AudioCapturePermissionTests {
    @Test(arguments: [
        (Int32?.some(0), AudioCapturePermissionStatus.granted),
        (1, .denied),
        (2, .notDetermined),
        (7, .unknown),
        (nil, .unknown),
    ])
    func preflightResultMapping(result: Int32?, expected: AudioCapturePermissionStatus) {
        #expect(AudioCapturePermissionStatus(preflightResult: result) == expected)
    }

    /// Guards our dependency on private API: if a macOS update removes these symbols, this fails loudly instead of the
    /// app quietly reporting "unknown".
    @Test func privateTCCFunctionsResolveOnThisMacOS() {
        #expect(TCCFunctions.shared.preflight != nil)
        #expect(TCCFunctions.shared.request != nil)
    }

    /// Preflight never prompts, so it's safe to call from a test. Whatever the machine's state, the answer must be one
    /// of the three documented values.
    @Test func preflightReturnsAKnownValue() throws {
        let preflight = try #require(TCCFunctions.shared.preflight)
        let result = preflight(TCCFunctions.audioCaptureService, nil)
        #expect([0, 1, 2].contains(result), "unexpected preflight result \(result)")
    }

    @Test func detectsThatItRunsUnderTests() {
        #expect(AppEnvironment.isRunningTests)
    }
}
