import ArgumentParser

extension Apps {
    /// `arlowe apps list [--all] [--json]`.
    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List routed apps and apps playing now.",
            discussion: "With --all, every app with audio, the system's own processes included."
        )

        @Flag(help: "Also list apps that aren't routed and aren't playing.")
        var all = false

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let fetched = try AppConnection.live().state(startingApp: true)
                let rows = AppsSelection.rows(in: fetched.state, all: all)
                if output.json {
                    print(try JSONOutput.pretty(AppsListView.json(rows, state: fetched.state)))
                } else {
                    AppsListView.lines(rows, all: all, style: Terminal.style).forEach { print($0) }
                }
            }
        }
    }
}
