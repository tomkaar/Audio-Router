import ArgumentParser

extension Devices {
    /// `arlowe devices rename <device> <name>` and `arlowe devices rename <device> --reset`.
    struct Rename: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Give a device your own name, or macOS's name back.",
            discussion: """
                The name shows everywhere: the panel, Raycast, the volume overlay and these lists. A device with a \
                mic and a speaker has one name for both.
                """
        )

        @Argument(help: "The device: its name or UID.", completion: .custom(Completions.allDevices))
        var device: String

        @Argument(help: "The new name. Leave it out with --reset.")
        var name: String?

        @Flag(help: "Go back to macOS's name for it.")
        var reset = false

        func validate() throws {
            try RenameArguments.validate(name: name, reset: reset)
        }

        func run() throws {
            try ChangeCommand.run { state in
                let target = try Targets.outputDevice(device, in: state)
                return if let name { RenamePlan.rename(target, to: name) } else { RenamePlan.reset(target) }
            }
        }
    }
}

/// Shared by `devices rename` and `inputs rename`: a name or `--reset`, never both or neither.
enum RenameArguments {
    static func validate(name: String?, reset: Bool) throws {
        if reset, name != nil { throw ValidationError("Give a new name or --reset, not both.") }
        if !reset, name == nil { throw ValidationError("Give the new name, or --reset for macOS's name.") }
        if let name, name.count > RenamePlan.maxLength {
            throw ValidationError("A name can be at most \(RenamePlan.maxLength) characters.")
        }
    }
}
