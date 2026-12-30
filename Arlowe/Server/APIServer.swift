import ArloweCore
import Foundation

/// The socket API, one of the two ways into the app (the panel is the other): it translates HTTP requests into calls on
/// the model, and the model's state into JSON.
///
///   APIRoutes      which request does what
///   APIProjection  the model's state as API types
///   StateEvents    the `GET /v1/events` stream
///   SocketServer   HTTP over the Unix socket
///
/// It knows the model; the model doesn't know it. The one thing it tells the model is whether the API is up
/// (`AppModel.apiState`), which the menu bar icon and the ⋯ menu show.
@MainActor
final class APIServer {
    let model: AppModel
    /// Subscribers of `GET /v1/events`. Lazy: its snapshot closure needs `self`.
    private(set) lazy var events = StateEvents { [unowned self] in self.encodedStateForAPI() }
    /// Lazy like `events`. `weak`: the socket must not keep its owner alive.
    private lazy var socket = SocketServer(socketURL: socketURL) { [weak self] request in
        self?.handle(request) ?? .error(.internalServerError, code: "shutting_down", message: "Arlowe Audio Router is quitting")
    }
    private let socketURL: URL

    /// Opens nothing until `start()`, so tests can call `handle` without a socket.
    init(model: AppModel, socketURL: URL = SocketServer.defaultSocketURL) {
        self.model = model
        self.socketURL = socketURL
    }

    /// Opens the socket in the background and reports to the model how that went.
    func start() {
        Task {
            do {
                try await socket.start()
                model.apiState = .listening(socket: socketURL.lastPathComponent)
            } catch {
                model.apiState = .failed(String(describing: error))
                Log.api.error("API not available: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func stop() {
        events.finishAll()   // end open event streams cleanly before the socket closes their connections
        socket.stop()
    }
}
