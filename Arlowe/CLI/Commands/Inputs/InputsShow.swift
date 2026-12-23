import ArgumentParser

extension Inputs {
    /// `arlowe inputs show <input>`.
    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show a hidden input in the lists again.",
            discussion: "Also for a hidden input that's unplugged, by the name Arlowe Audio Router remembers."
        )

        @Argument(help: "The input: its name or UID.", completion: .custom(Completions.hiddenInputs))
        var input: String

        func run() throws {
            try ChangeCommand.run { state in
                HidePlan.show(try Targets.listedDevice(input, devices: state.inputDevices, hidden: state.hiddenInputs,
                                                       kind: "input"),
                              side: .input)
            }
        }
    }
}
