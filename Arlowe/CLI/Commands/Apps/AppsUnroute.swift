import ArgumentParser

extension Apps {
    /// `arlowe apps unroute <app> [--device <device>]`.
    struct Unroute: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Stop routing an app: it plays on the system default again.",
            discussion: "With --device, stop playing it on that one device only."
        )

        @Argument(help: "The app: its name or bundle ID.", completion: .custom(Completions.routedApps))
        var app: String

        @Option(help: "Stop playing it on this one of its devices only.", completion: .custom(Completions.appDestinations))
        var device: String?

        func run() throws {
            try ChangeCommand.run { state in
                let app = try Targets.app(app, in: state)
                return RoutePlan.unroute(app, destination: try device.map { try Targets.destination($0, of: app) })
            }
        }
    }
}
