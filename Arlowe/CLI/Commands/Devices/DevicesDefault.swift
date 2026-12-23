import ArgumentParser

extension Devices {
    /// `arlowe devices default <device>`.
    struct Default: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make a device the default output.",
            discussion: "Like System Settings ▸ Sound ▸ Output. Apps that follow the system default move with it."
        )

        @Argument(help: "The device: its name or UID.", completion: .custom(Completions.devicesWithoutDefault))
        var device: String

        func run() throws {
            try ChangeCommand.run { state in
                DevicePlan.makeDefault(try Targets.outputDevice(device, in: state))
            }
        }
    }
}
