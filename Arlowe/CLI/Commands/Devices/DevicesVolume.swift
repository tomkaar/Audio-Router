import ArgumentParser

extension Devices {
    /// `arlowe devices volume <device> <volume>`.
    struct Volume: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Set a device's own volume, 0–100. Also unmutes it.",
            discussion: "The device's volume, as the volume keys change it. Use \"default\" for the default output."
        )

        @Argument(help: "The device: its name, UID, or \"default\".", completion: .custom(Completions.devices))
        var device: String

        @Argument(help: ArgumentHelp("The volume, 0–100.", valueName: "volume"))
        var volume: Percent

        func run() throws {
            try ChangeCommand.run { state in
                DevicePlan.level(.volume(volume.fraction), device: try Targets.outputDevice(device, in: state))
            }
        }
    }
}
