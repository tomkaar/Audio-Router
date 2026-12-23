import ArgumentParser

/// `arlowe devices …`: the group (see Apps.swift).
struct Devices: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List output devices and control them.",
        subcommands: [List.self]
    )
}
