import ArgumentParser

extension Devices {
    /// `arlowe devices list [--all] [--json]`.
    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List output devices, the default first.",
            discussion: "Hidden devices are left out unless something uses them. With --all, every connected output."
        )

        @Flag(help: "Also list hidden devices nothing uses.")
        var all = false

        @OptionGroup var output: OutputOptions

        func run() throws {
            try CommandRunner.run {
                let fetched = try AppConnection.live().state(startingApp: true)
                let devices = DevicesSelection.devices(in: fetched.state, all: all)
                if output.json {
                    print(try JSONOutput.pretty(DevicesListView.JSON(devices: devices)))
                } else {
                    DevicesListView.lines(devices, state: fetched.state, style: Terminal.style).forEach { print($0) }
                }
            }
        }
    }
}
