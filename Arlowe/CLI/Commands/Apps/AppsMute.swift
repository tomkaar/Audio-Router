import ArgumentParser

extension Apps {
    /// `arlowe apps mute <app> [--device <device>]`.
    struct Mute: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Mute an app, on every device it plays on.",
            discussion: "An app that isn't routed yet gets a rule that follows the system default."
        )

        @Argument(help: "The app: its name or bundle ID.", completion: .custom(Completions.apps))
        var app: String

        @Option(help: "Mute it on this one of its devices only.", completion: .custom(Completions.appDestinations))
        var device: String?

        func run() throws {
            try ChangeCommand.run { state in
                let app = try Targets.app(app, in: state)
                return try LevelPlan.plan(.mute, app: app, destination: device.map { try Targets.destination($0, of: app) })
            }
        }
    }
}
