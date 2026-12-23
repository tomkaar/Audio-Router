import ArgumentParser

/// `arlowe keys …`: the device the volume keys (F10/F11/F12) control, like the panel's ⌨ menu and Raycast's Active
/// Audio Device. `arlowe keys` alone shows it.
struct Keys: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Choose the device the volume keys control.",
        subcommands: [Show.self, SetDevice.self, Reset.self],
        defaultSubcommand: Show.self
    )
}
