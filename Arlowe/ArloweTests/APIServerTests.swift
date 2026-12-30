import ArloweContracts
import Foundation
import Testing
@testable import Arlowe
@testable import ArloweCore

/// `APIServer` as the app uses it: started on a real (temporary) socket, telling the panel how that went. The routes
/// are covered in APIRoutesTests, the socket itself in SocketServerTests.
@MainActor
struct APIServerTests {
    private func makeModel() -> AppModel {
        return AppModel(permission: AudioCapturePermission(preflight: { 0 }),
                        store: RulesStore(storage: FakeSettingsStorage()),
                        devices: FakeDeviceMonitor(), processes: FakeProcessMonitor(), backend: FakeBackend(),
                        accessibility: FakeAccessibility().permission(), keyTap: FakeVolumeKeyTap())
    }

    /// The server and a panel wired as in `ArloweApp`.
    private func makeServer(_ url: URL) -> (APIServer, PanelModel) {
        let panel = PanelModel(app: makeModel())
        return (APIServer(model: panel.app, socketURL: url) { panel.apiState = $0 }, panel)
    }

    /// Short: Unix socket paths are limited to 103 bytes.
    private func socketURL(_ name: String = "as-\(UUID().uuidString.prefix(8)).sock") -> URL {
        FileManager.default.temporaryDirectory.appending(path: name)
    }

    @Test func servesTheModelsStateAndReportsListening() async throws {
        let url = socketURL()
        let (api, panel) = makeServer(url)
        #expect(panel.apiState == .notStarted)
        api.start()
        #expect(await waitUntil { panel.apiState != .notStarted })
        #expect(panel.apiState == .listening(socket: url.lastPathComponent))

        let response = try await UnixSocketClient.send("GET /v1/state HTTP/1.1\r\n\r\n", to: url.path)
        #expect(response.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(response.contains(#""version":"\#(AppEnvironment.version)""#))

        api.stop()
        await #expect(throws: (any Error).self) { try await UnixSocketClient.send("GET /v1/state HTTP/1.1\r\n\r\n", to: url.path) }
    }

    @Test func reportsWhyItCouldNotStart() async {
        let url = socketURL(String(repeating: "x", count: 120))
        let (api, panel) = makeServer(url)
        api.start()
        #expect(await waitUntil { panel.apiState != .notStarted })
        #expect(panel.apiState == .failed("Socket path is too long for a Unix socket: \(url.path)"))
    }
}
