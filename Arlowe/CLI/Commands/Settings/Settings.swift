import ArgumentParser

/// `arlowe settings …`: the app's preferences (the volume overlay's). `arlowe settings` alone shows them.
struct Settings: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Show and change Arlowe Audio Router's settings.",
        discussion: """
            With the Raycast extension, its own preferences win: Raycast sends them the next time one of its commands \
            or widgets runs.
            """,
        subcommands: [Show.self, Overlay.self, Position.self],
        defaultSubcommand: Show.self
    )
}
