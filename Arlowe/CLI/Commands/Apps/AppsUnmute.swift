import ArgumentParser

extension Apps {
    /// `arlowe apps unmute <app> [--device <device>]`.
    struct Unmute: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Unmute an app, on every device it plays on.",
            discussion: "It plays at the volume it had before it was muted."
        )

        @Argument(help: "The app: its name or bundle ID.", completion: .custom(Completions.apps))
        var app: String

        @Option(help: "Unmute it on this one of its devices only.", completion: .custom(Completions.appDestinations))
        var device: String?

        func run() throws {
            try ChangeCommand.run { state in
                let app = try Targets.app(app, in: state)
                return try LevelPlan.plan(.unmute, app: app, destination: device.map { try Targets.destination($0, of: app) })
            }
        }
    }
}
