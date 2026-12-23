import ArgumentParser

extension Inputs {
    /// `arlowe inputs rename <input> <name>` and `arlowe inputs rename <input> --reset`.
    struct Rename: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Give an input your own name, or macOS's name back.",
            discussion: "A device with a mic and a speaker has one name for both: this renames its output too."
        )

        @Argument(help: "The input: its name or UID.", completion: .custom(Completions.allInputs))
        var input: String

        @Argument(help: "The new name. Leave it out with --reset.")
        var name: String?

        @Flag(help: "Go back to macOS's name for it.")
        var reset = false

        func validate() throws {
            try RenameArguments.validate(name: name, reset: reset)
        }

        func run() throws {
            try ChangeCommand.run { state in
                let target = try Targets.inputDevice(input, in: state)
                return if let name { RenamePlan.rename(target, to: name) } else { RenamePlan.reset(target) }
            }
        }
    }
}
