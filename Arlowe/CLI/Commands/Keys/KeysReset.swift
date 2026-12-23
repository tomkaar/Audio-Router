import ArgumentParser

extension Keys {
    /// `arlowe keys reset`.
    struct Reset: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Hand the volume keys back to macOS: they control the default output again.",
            discussion: "No device's volume changes."
        )

        func run() throws {
            try ChangeCommand.run { state in KeysPlan.reset(in: state) }
        }
    }
}
