import Testing
@testable import Arlowe
@testable import ArloweAudio
@testable import ArloweCore

struct AudioBackendTests {
    /// The real backend surfaces RouteSession's typed errors unchanged. Fails before any HAL resource is created.
    @Test func coreAudioBackendReportsAMissingDevice() {
        let error = #expect(throws: RouteError.self) {
            _ = try CoreAudioBackend().startRoute(target: .bundleIDs(["com.apple.Music"]), outputUID: "no-such-device")
        }
        #expect(error == .outputDeviceNotFound(uid: "no-such-device"))
    }

    @Test func fakeBackendRecordsStartsAndStops() throws {
        let backend = FakeBackend()
        let route = try backend.startRoute(target: .bundleIDs(["a"]), outputUID: "dev")
        #expect(backend.running.count == 1)

        route.stop()
        #expect(backend.running.isEmpty)
        #expect(backend.started.count == 1)
    }

    @Test func fakeBackendFailsOnRequest() {
        let backend = FakeBackend()
        backend.failure = { _, uid in uid == "bad" ? .outputDeviceNotFound(uid: uid) : nil }

        #expect(throws: RouteError.self) { _ = try backend.startRoute(target: .bundleIDs(["a"]), outputUID: "bad") }
        #expect(backend.started.isEmpty)
    }
}
