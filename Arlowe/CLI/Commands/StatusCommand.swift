import ArgumentParser

/// `arlowe status`. The one command that never starts the app (decision Q13): it answers "is it running?", so a
/// script can use it as a check: exit 3 when it isn't.
struct Status: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show what Arlowe Audio Router is doing.",
        discussion: "Never starts the app. Exits with 3 when it isn't running."
    )

    @OptionGroup var output: OutputOptions

    func run() throws {
        try CommandRunner.run {
            let fetched = try AppConnection.live().state(startingApp: false)
            if output.json {
                print(try JSONOutput.pretty(raw: fetched.json))
            } else {
                StatusView.lines(fetched.state, cliVersion: CLIVersion.current, style: Terminal.style)
                    .forEach { print($0) }
            }
        }
    }
}
