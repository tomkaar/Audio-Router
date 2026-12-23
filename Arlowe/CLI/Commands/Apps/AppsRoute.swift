import ArgumentParser

extension Apps {
    /// `arlowe apps route <app> <device> [--add]`.
    struct Route: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Play an app on a device.",
            discussion: """
                Replaces where it plays now: afterwards it plays only there. With --add, also there.
                Use "default" as the device to follow the system default output.
                """
        )

        @Argument(help: "The app: its name, or a bundle ID for an app that isn't running.",
                  completion: .custom(Completions.apps))
        var app: String

        @Argument(help: "The device: its name, UID, or \"default\".", completion: .custom(Completions.devices))
        var device: String

        @Flag(help: "Keep the devices it plays on now and add this one.")
        var add = false

        func run() throws {
            try ChangeCommand.run { state in
                RoutePlan.route(try Targets.app(app, in: state), to: try Targets.device(device, in: state), add: add)
            }
        }
    }
}
