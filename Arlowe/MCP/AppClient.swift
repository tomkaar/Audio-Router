import ArloweContracts
import Foundation
import MCP

/// Thrown by the `require*` helpers in `MCPToolResult` to abort a tool body with a pre-made `CallTool.Result`.
/// Caught by `MCPToolResult.withApp` and returned verbatim, so helpers can fail cleanly with one line.
struct MCPToolFailure: Error {
    let result: CallTool.Result
}

/// An MCP tool's handle on the running App. Everything the MCP server reads or writes goes through this struct,
/// which hides the `APIClient` + blocking-socket pair behind `Sendable` async closures so tests can hand each tool
/// a pre-baked response (the `AppConnectionTests` fake-fetch pattern) instead of binding to a real socket.
struct MCPAppClient: Sendable {
    /// Returns the current full state.
    var fetchState: @Sendable () async throws -> API.State
    /// Sends a `PUT` with a JSON body and returns the raw response body (observe tools reparse `state` after, so
    /// adjust/route handlers mostly ignore this and re-fetch for the authoritative view). Throws `NotRunning` or
    /// an `AppError` the API returned. Defaults to a stub that raises `NotRunning` so observe tests that only
    /// stub `fetchState` don't have to supply one.
    var put: @Sendable (_ path: String, _ body: Data) async throws -> Data = { _, _ in throw NotRunning() }
    /// Sends a `DELETE` for routes that remove a rule or reset state. The API answers `204` with an empty body in
    /// the normal case. Defaulted to a stub so unrelated tests don't need to wire it.
    var delete: @Sendable (_ path: String) async throws -> Void = { _ in throw NotRunning() }

    /// Signals "the app isn't running" without leaking the concrete `APIClient.Failure` into tool code. Tools map
    /// this straight to a tool-level `arlowe_not_running` error result.
    struct NotRunning: Error {}

    /// An error the App returned (the socket answered, but with 4xx/5xx). Carries the API's own `code`/`message`
    /// so tool results can echo them back to the model without translation.
    struct AppError: Error {
        let status: Int
        let code: String
        let message: String
    }

    /// Encodes `body` as JSON, PUTs it, and decodes the response. The default empty `Data()` overload is for
    /// endpoints like `/v1/hidden-inputs/{uid}` that take no body.
    func putAndDecode<Response: Decodable>(_ path: String, body: Data = Data()) async throws -> Response {
        let data = try await put(path, body)
        return try JSONDecoder().decode(Response.self, from: data)
    }

    func putAndDecode<Body: Encodable, Response: Decodable>(_ path: String, body: Body) async throws -> Response {
        try await putAndDecode(path, body: JSONEncoder().encode(body))
    }

    /// Live client talking to the app's default socket path. The blocking call hops off the actor via
    /// `Task.detached` so it doesn't stall the MCP server's main task.
    static func live(socketPath: String = API.defaultSocketURL.path) -> MCPAppClient {
        MCPAppClient(
            fetchState: {
                try await Task.detached {
                    let client = APIClient(socketPath: socketPath)
                    do {
                        return try client.state()
                    } catch APIClient.Failure.notRunning {
                        throw NotRunning()
                    }
                }.value
            },
            put: { path, body in
                try await Task.detached {
                    let client = APIClient(socketPath: socketPath)
                    do {
                        return try client.request("PUT", path, body: body)
                    } catch APIClient.Failure.notRunning {
                        throw NotRunning()
                    } catch APIClient.Failure.api(let status, let code, let message) {
                        throw AppError(status: status, code: code, message: message)
                    }
                }.value
            },
            delete: { path in
                try await Task.detached {
                    let client = APIClient(socketPath: socketPath)
                    do {
                        try client.delete(path)
                    } catch APIClient.Failure.notRunning {
                        throw NotRunning()
                    } catch APIClient.Failure.api(let status, let code, let message) {
                        throw AppError(status: status, code: code, message: message)
                    }
                }.value
            }
        )
    }
}
