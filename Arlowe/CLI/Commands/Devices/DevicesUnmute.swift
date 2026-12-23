import ArgumentParser

extension Devices {
    /// `arlowe devices unmute <device>`.
    struct Unmute: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Unmute a device.")

        @Argument(help: "The device: its name, UID, or \"default\".", completion: .custom(Completions.devices))
        var device: String

        func run() throws {
            try ChangeCommand.run { state in
                DevicePlan.level(.unmute, device: try Targets.outputDevice(device, in: state))
            }
        }
    }
}
