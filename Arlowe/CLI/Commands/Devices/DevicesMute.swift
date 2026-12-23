import ArgumentParser

extension Devices {
    /// `arlowe devices mute <device>`.
    struct Mute: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Mute a device.")

        @Argument(help: "The device: its name, UID, or \"default\".", completion: .custom(Completions.devices))
        var device: String

        func run() throws {
            try ChangeCommand.run { state in
                DevicePlan.level(.mute, device: try Targets.outputDevice(device, in: state))
            }
        }
    }
}
