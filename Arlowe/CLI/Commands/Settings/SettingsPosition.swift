import ArgumentParser

extension Settings {
    /// `arlowe settings overlay-position top-left|top-middle|top-right`. Named `Position`, not `OverlayPosition`:
    /// that's the value's type.
    struct Position: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "overlay-position",
            abstract: "Choose where the volume overlay shows.",
            discussion: "Along the top of the screen with the mouse, under the menu bar."
        )

        @Argument(help: "top-left, top-middle or top-right.")
        var position: OverlayPosition

        func run() throws {
            try ChangeCommand.run { state in SettingsPlan.position(position, current: state.settings) }
        }
    }
}
