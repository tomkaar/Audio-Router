import ArgumentParser

extension Inputs {
    /// `arlowe inputs volume <input> <volume>`.
    struct Volume: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Set an input's level (gain), 0–100.",
            discussion: "Doesn't unmute a muted input: use `arlowe inputs unmute` for that."
        )

        @Argument(help: "The input: its name, UID, or \"default\".", completion: .custom(Completions.inputs))
        var input: String

        @Argument(help: ArgumentHelp("The level, 0–100.", valueName: "volume"))
        var volume: Percent

        func run() throws {
            try ChangeCommand.run { state in
                InputPlan.level(.volume(volume.fraction), input: try Targets.inputDevice(input, in: state))
            }
        }
    }
}
