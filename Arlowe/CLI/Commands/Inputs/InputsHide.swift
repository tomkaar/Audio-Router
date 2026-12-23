import ArgumentParser

extension Inputs {
    /// `arlowe inputs hide <input>`.
    struct Hide: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Hide an input from the lists.",
            discussion: """
                Hides only the input side: a device with a speaker too stays among the outputs. The default input \
                stays listed while it's the default.
                """
        )

        @Argument(help: "The input: its name or UID.", completion: .custom(Completions.hideableInputs))
        var input: String

        func run() throws {
            try ChangeCommand.run { state in
                let target = try Targets.inputDevice(input, in: state)
                return HidePlan.hide(uid: target.uid, name: target.name, isHidden: target.isHidden, side: .input,
                                     inUse: target.isDefault)
            }
        }
    }
}
