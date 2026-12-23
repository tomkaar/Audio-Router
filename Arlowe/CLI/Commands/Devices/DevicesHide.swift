import ArgumentParser

extension Devices {
    /// `arlowe devices hide <device>`.
    struct Hide: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Hide a device from the lists and pickers.",
            discussion: """
                Like the panel's Show in Lists. Hiding stops nothing: a hidden device still plays, and stays listed \
                while something uses it (the default output, the volume keys, an app routed to it).
                """
        )

        @Argument(help: "The device: its name or UID.", completion: .custom(Completions.hideableDevices))
        var device: String

        func run() throws {
            try ChangeCommand.run { state in
                let target = try Targets.outputDevice(device, in: state)
                return HidePlan.hide(uid: target.uid, name: target.name, isHidden: target.isHidden, side: .output,
                                     inUse: DevicesSelection.inUseUIDs(in: state).contains(target.uid))
            }
        }
    }
}
