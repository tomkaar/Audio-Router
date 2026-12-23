import ArgumentParser

extension Apps {
    /// `arlowe apps volume <app> <volume> [--device <device> | --all]`.
    struct Volume: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Set an app's volume, 0–100. Also unmutes it.",
            discussion: """
                For an app on several devices, say which with --device, or use --all for every one.
                An app that isn't routed yet gets a rule that follows the system default.
                """
        )

        @Argument(help: "The app: its name or bundle ID.", completion: .custom(Completions.apps))
        var app: String

        @Argument(help: ArgumentHelp("The volume, 0–100.", valueName: "volume"))
        var volume: Percent

        @Option(help: "Set it on this one of the app's devices only.", completion: .custom(Completions.appDestinations))
        var device: String?

        @Flag(help: "Set it on every device the app plays on.")
        var all = false

        func validate() throws {
            if device != nil, all { throw ValidationError("Use --device or --all, not both.") }
        }

        func run() throws {
            try ChangeCommand.run { state in
                let app = try Targets.app(app, in: state)
                return try LevelPlan.plan(.volume(volume.fraction), app: app,
                                          destination: device.map { try Targets.destination($0, of: app) }, all: all)
            }
        }
    }
}
