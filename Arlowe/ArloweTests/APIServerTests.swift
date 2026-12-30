import ArloweContracts
import Foundation
import Testing
@testable import Arlowe

/// `APIServer` as the app uses it: started on a real (temporary) socket, telling the model how that went. The routes
/// are covered in APIRoutesTests, the socket itself in SocketServerTests.
@MainActor
struct APIServerTests {
    private func makeModel() -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appending(path: "APIServerTests-\(UUID().uuidString)")
        return AppModel(permission: AudioCapturePermission(preflight: { 0 }),
                        store: RulesStore(fileURL: folder.appending(path: "settings.json")),
                        devices: FakeDeviceMonitor(), processes: FakeProcessMonitor(), backend: FakeBackend(),
                        accessibility: FakeAccessibility().permission(), keyTap: FakeVolumeKeyTap())
    }

    /// Short: Unix socket paths are limited to 103 bytes.
    private func socketURL(_ name: String = "as-\(UUID().uuidString.prefix(8)).sock") -> URL {
        FileManager.default.temporaryDirectory.appending(path: name)
    }

    @Test func servesTheModelsStateAndReportsListening() async throws {
        let model = makeModel()
        let url = socketURL()
        let api = APIServer(model: model, socketURL: url)
        #expect(model.apiState == .notStarted)
        api.start()
        #expect(await waitUntil { model.apiState != .notStarted })
        #expect(model.apiState == .listening(socket: url.lastPathComponent))

        let response = try await UnixSocketClient.send("GET /v1/state HTTP/1.1\r\n\r\n", to: url.path)
        #expect(response.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(response.contains(#""version":"\#(AppEnvironment.version)""#))

        api.stop()
        await #expect(throws: (any Error).self) { try await UnixSocketClient.send("GET /v1/state HTTP/1.1\r\n\r\n", to: url.path) }
    }

    @Test func reportsWhyItCouldNotStart() async {
        let model = makeModel()
        let url = socketURL(String(repeating: "x", count: 120))
        APIServer(model: model, socketURL: url).start()
        #expect(await waitUntil { model.apiState != .notStarted })
        #expect(model.apiState == .failed("Socket path is too long for a Unix socket: \(url.path)"))
    }
}
