import ArgumentParser

extension Inputs {
    /// `arlowe inputs default <input>`.
    struct Default: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make an input the default input.",
            discussion: "Like System Settings ▸ Sound ▸ Input: the mic apps record from unless they pick their own."
        )

        @Argument(help: "The input: its name or UID.", completion: .custom(Completions.inputsWithoutDefault))
        var input: String

        func run() throws {
            try ChangeCommand.run { state in InputPlan.makeDefault(try Targets.inputDevice(input, in: state)) }
        }
    }
}
