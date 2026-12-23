import ArgumentParser

/// `arlowe apps …`: the group. Its subcommands are nested types in their own files (`Apps.List` in AppsList.swift),
/// which ArgumentParser names after the type: `Apps.List` → `arlowe apps list`.
struct Apps: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List apps and control how they play.",
        subcommands: [List.self, Mute.self, Unmute.self, Volume.self, Route.self, Unroute.self]
    )
}
