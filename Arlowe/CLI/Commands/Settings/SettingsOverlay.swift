import ArgumentParser

extension Settings {
    /// `arlowe settings overlay on|off`.
    struct Overlay: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Turn the volume overlay on or off.",
            discussion: "The overlay shows the level when the volume keys change a device Arlowe Audio Router controls."
        )

        @Argument(help: "on or off.")
        var value: OnOff

        func run() throws {
            try ChangeCommand.run { state in SettingsPlan.overlay(value, current: state.settings) }
        }
    }
}
