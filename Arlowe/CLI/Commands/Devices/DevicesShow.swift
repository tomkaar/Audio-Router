import ArgumentParser

extension Devices {
    /// `arlowe devices show <device>`.
    struct Show: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show a hidden device in the lists again.",
            discussion: "Also for a hidden device that's unplugged, by the name Arlowe Audio Router remembers."
        )

        @Argument(help: "The device: its name or UID.", completion: .custom(Completions.hiddenDevices))
        var device: String

        func run() throws {
            try ChangeCommand.run { state in
                HidePlan.show(try Targets.listedDevice(device, devices: state.devices, hidden: state.hiddenDevices,
                                                       kind: "device"),
                              side: .output)
            }
        }
    }
}
