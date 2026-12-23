import ArgumentParser

extension Inputs {
    /// `arlowe inputs mute <input>`.
    struct Mute: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Mute an input.")

        @Argument(help: "The input: its name, UID, or \"default\".", completion: .custom(Completions.inputs))
        var input: String

        func run() throws {
            try ChangeCommand.run { state in InputPlan.level(.mute, input: try Targets.inputDevice(input, in: state)) }
        }
    }
}
