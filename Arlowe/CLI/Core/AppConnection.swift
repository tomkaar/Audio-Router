import ArloweContracts
import Foundation

/// The state as the app reports it, decoded and as raw JSON (for `--json`, which prints the app's own fields,
/// including any this tool doesn't know yet).
struct FetchedState {
    let state: API.State
    let json: Data
}

/// Gets `/v1/state`, starting the app first when it isn't running (decision Q13: every command but `status`).
///
/// The steps that touch the outside world are closures, so tests can play "not running, then answering" without a
/// socket or a real app: `live()` fills them in.
struct AppConnection {
    /// One `GET /v1/state`: the body.
    var fetch: () throws(APIClient.Failure) -> Data
    /// Starts the app (`open`). Returns once it's launched, not once it answers.
    var launchApp: () throws -> Void
    var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    var now: () -> Date = { Date() }
    /// Progress for people, on stderr so `--json` output stays clean.
    var notify: (String) -> Void = { Terminal.printError($0) }
    /// How long the app may take to answer once started. Its socket opens last, once routes are in place.
    var startTimeout: TimeInterval = 5
    var pollInterval: TimeInterval = 0.15

    static func live(client: APIClient = APIClient()) -> AppConnection {
        AppConnection(
            fetch: { () throws(APIClient.Failure) -> Data in try client.request("GET", "/v1/state") },
            launchApp: {
                let open = Process()
                open.executableURL = URL(filePath: "/usr/bin/open")
                open.arguments = AppLocator.openArguments(app: AppLocator.enclosingApp())
                try open.run()
                open.waitUntilExit()
                guard open.terminationStatus == 0 else {
                    throw CLIError.couldNotStart("macOS couldn't open it (open exited with \(open.terminationStatus))")
                }
            }
        )
    }

    /// `startingApp: false` (only `status`): not running is `CLIError.notRunning`, and nothing is started.
    func state(startingApp: Bool) throws -> FetchedState {
        switch attempt() {
        case .success(let json):
            return try Self.decode(json)
        case .failure(.notRunning):
            guard startingApp else { throw CLIError.notRunning }
            return try startAndWait()
        case .failure(let failure):
            throw failure
        }
    }

    private func startAndWait() throws -> FetchedState {
        notify("Starting Arlowe Audio Router…")
        do {
            try launchApp()
        } catch let error as CLIError {
            throw error
        } catch {
            throw CLIError.couldNotStart("\(error)")
        }
        let deadline = now().addingTimeInterval(startTimeout)
        while true {
            sleep(pollInterval)
            switch attempt() {
            case .success(let json):
                return try Self.decode(json)
            case .failure(.notRunning):
                if now() >= deadline {
                    throw CLIError.couldNotStart("it didn't answer within \(Int(startTimeout)) seconds")
                }
            case .failure(let failure):
                throw failure
            }
        }
    }

    private func attempt() -> Result<Data, APIClient.Failure> {
        Result { () throws(APIClient.Failure) -> Data in try fetch() }
    }

    static func decode(_ json: Data) throws -> FetchedState {
        do {
            return FetchedState(state: try JSONDecoder().decode(API.State.self, from: json), json: json)
        } catch {
            throw CLIError.failed("Arlowe Audio Router answered something unexpected: \(error)")
        }
    }
}
