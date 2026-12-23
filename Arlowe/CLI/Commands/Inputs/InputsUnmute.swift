import ArgumentParser

extension Inputs {
    /// `arlowe inputs unmute <input>`.
    struct Unmute: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Unmute an input.")

        @Argument(help: "The input: its name, UID, or \"default\".", completion: .custom(Completions.inputs))
        var input: String

        func run() throws {
            try ChangeCommand.run { state in InputPlan.level(.unmute, input: try Targets.inputDevice(input, in: state)) }
        }
    }
}
