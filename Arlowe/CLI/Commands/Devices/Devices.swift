import ArgumentParser

/// `arlowe devices …`: the group (see Apps.swift).
struct Devices: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List output devices and control them.",
        subcommands: [List.self, Default.self, Volume.self, Mute.self, Unmute.self, Hide.self, Show.self, Rename.self]
    )
}
