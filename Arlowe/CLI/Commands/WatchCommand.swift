import ArgumentParser
import ArloweContracts
import Foundation

/// `arlowe watch [--json]`: the status, again after every change, until Ctrl-C. Reads `GET /v1/events`, the stream
/// Raycast's lists use: the app sends the whole state at once on connect, then after every change.
struct Watch: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show the status again after every change, until you stop it (Ctrl-C).",
        discussion: """
            With --json, one line of JSON per change: the whole state, as in GET /v1/state. Ends with exit code 3 \
            when Arlowe Audio Router quits.
            """
    )

    @Flag(help: "Print each state as one line of JSON instead of the status screen.")
    var json = false

    func run() throws {
        try CommandRunner.run {
            _ = try AppConnection.live().state(startingApp: true)  // starts it first, like every command but status
            let redraw = isatty(STDOUT_FILENO) == 1 && !json
            let style = Terminal.style
            try APIClient().events("/v1/events") { event in
                guard event.name == "state" else { return true }
                if json {
                    print(event.data)
                } else if let state = try? JSONDecoder().decode(API.State.self, from: Data(event.data.utf8)) {
                    print(WatchView.frame(state, at: Date(), redraw: redraw, style: style), terminator: "")
                }
                fflush(stdout)  // a pipe is buffered: each change should reach the reader at once
                return true
            }
            throw CLIError.stopped  // the stream ended: the app quit
        }
    }
}
