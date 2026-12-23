import ArgumentParser

extension Keys {
    /// `arlowe keys [show] [--json]`.
    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show which device the volume keys control.")

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let state = try AppConnection.live().state(startingApp: true).state
                if output.json {
                    print(try JSONOutput.pretty(KeysView.JSON(activeAudioDevice: state.activeAudioDevice)))
                } else {
                    KeysView.lines(state, style: Terminal.style).forEach { print($0) }
                }
            }
        }
    }
}
