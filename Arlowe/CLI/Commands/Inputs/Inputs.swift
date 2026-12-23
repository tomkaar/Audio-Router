import ArgumentParser

/// `arlowe inputs …`: microphones and other inputs, like `devices` for outputs. A device with a mic and a speaker
/// (EarPods) is in both groups, under one UID and one name, with separate levels and separately hidden.
struct Inputs: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "List input devices (microphones) and control them.",
        subcommands: [List.self, Default.self, Volume.self, Mute.self, Unmute.self, Hide.self, Show.self, Rename.self]
    )
}
