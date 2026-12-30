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
/// It knows the model; the model doesn't know it. Whether the API is up it reports to `onStateChange`: the app passes that
/// on to the panel, which shows it. The server doesn't know the panel either.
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
    private let onStateChange: @MainActor (APIState) -> Void

    /// Opens nothing until `start()`, so tests can call `handle` without a socket.
    /// - Parameter onStateChange: told once `start()` knows whether the API is up.
    init(model: AppModel, socketURL: URL = SocketServer.defaultSocketURL,
         onStateChange: @escaping @MainActor (APIState) -> Void = { _ in }) {
        self.model = model
        self.socketURL = socketURL
        self.onStateChange = onStateChange
    }

    /// Opens the socket in the background and reports how that went.
    func start() {
        Task {
            do {
                try await socket.start()
                onStateChange(.listening(socket: socketURL.lastPathComponent))
            } catch {
                onStateChange(.failed(String(describing: error)))
                Log.api.error("API not available: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func stop() {
        events.finishAll()   // end open event streams cleanly before the socket closes their connections
        socket.stop()
    }
}

/// The HTTP API's state, for whoever shows it (the panel's ⋯ menu and Arlowe's mood).
enum APIState: Equatable, Sendable, CustomStringConvertible {
    /// Before `APIServer.start` finishes, and for good in tests without a server.
    case notStarted
    case listening(socket: String)
    case failed(String)

    var description: String {
        switch self {
        case .notStarted: "not started"
        case .listening(let socket): "listening on \(socket)"
        case .failed(let error): error
        }
    }
}
