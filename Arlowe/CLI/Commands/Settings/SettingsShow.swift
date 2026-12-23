import ArgumentParser

extension Settings {
    /// `arlowe settings [show] [--json]`.
    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show the settings.")

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let state = try AppConnection.live().state(startingApp: true).state
                if output.json {
                    print(try JSONOutput.pretty(SettingsView.JSON(settings: state.settings)))
                } else {
                    SettingsView.lines(state.settings, style: Terminal.style).forEach { print($0) }
                }
            }
        }
    }
}
