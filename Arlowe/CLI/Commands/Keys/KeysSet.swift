import ArgumentParser

extension Keys {
    /// `arlowe keys set <device>`. (Not `struct Set`: inside `Keys` that would hide Swift's `Set`.)
    struct SetDevice: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set",
            abstract: "Make the volume keys control a device instead of the default output.",
            discussion: """
                Needs Accessibility: the first time, macOS asks for it. "default" hands the keys back to macOS, \
                like `arlowe keys reset`.
                """
        )

        @Argument(help: "The device: its name, UID, or \"default\".", completion: .custom(Completions.devices))
        var device: String

        func run() throws {
            try ChangeCommand.run { state in
                KeysPlan.set(try Targets.device(device, in: state), in: state)
            } afterwards: { client in
                // The keys may not be taken after all (no Accessibility yet, a refused tap): say why.
                guard let active = try? client.state().activeAudioDevice else { return nil }
                return KeysPlan.problem(active)
            }
        }
    }
}
