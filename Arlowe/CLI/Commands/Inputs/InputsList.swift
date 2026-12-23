import ArgumentParser

extension Inputs {
    /// `arlowe inputs list [--all] [--json]`.
    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List input devices, the default first.",
            discussion: "Hidden inputs are left out unless one is the default. With --all, every connected input."
        )

        @Flag(help: "Also list hidden inputs.")
        var all = false

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let state = try AppConnection.live().state(startingApp: true).state
                let inputs = InputsSelection.inputs(in: state, all: all)
                if output.json {
                    print(try JSONOutput.pretty(InputsListView.JSON(inputDevices: inputs)))
                } else {
                    InputsListView.lines(inputs, style: Terminal.style).forEach { print($0) }
                }
            }
        }
    }
}
