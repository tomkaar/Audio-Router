import ArgumentParser

/// `arlowe`: the root command. It does nothing on its own (no arguments prints the help); the work is in its
/// subcommands (CLI/Commands/).
///
/// ArgumentParser gives every command `--help`, and the root also `--version` (from `version` below) and
/// `--generate-completion-script zsh|bash|fish`. `commandName` is what help and completion scripts call the tool,
/// whatever the file is named: inside the app it's `arlowe-cli` (`Arlowe` and `arlowe` would be the same file on a
/// case-insensitive disk), and the symlink people type is `arlowe`.
@available(macOS 10.15, macCatalyst 13, iOS 13, tvOS 13, watchOS 6, *)
struct ArloweCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "arlowe",
        abstract: "Control Arlowe Audio Router from the command line.",
        discussion: """
            Talks to the running Arlowe Audio Router over its local socket, like the Raycast extension does.
            """,
        version: CLIVersion.current,
        subcommands: [Status.self, Watch.self, Apps.self, Devices.self, Inputs.self, Keys.self, Settings.self, MCP.self]
    )
}
