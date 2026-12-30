import ArgumentParser
import ArloweContracts

extension MCP {
    /// `arlowe mcp allow <tier>`: allow one of observe, adjust, or route. Pair with `arlowe mcp deny <tier>` to
    /// take it back. Running MCP sessions pick the change up live (16.10).
    struct Allow: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Allow an MCP tier (observe, adjust, or route).",
            discussion: """
                observe: read audio state (devices, apps, rules, volumes).
                adjust:  change volumes and mutes on apps, the system, and devices.
                route:   send an app's audio to a device, clear its route, or change the system default.
                """
        )

        @Argument(help: "observe, adjust, or route.")
        var tier: TierArgument

        func run() throws {
            try ChangeCommand.run { state in MCPSettingsPlan.allow(tier.value, true, current: state.settings.mcp) }
        }
    }

    /// `arlowe mcp deny <tier>`: deny one of observe, adjust, or route. The MCP server removes those tools from
    /// its advertised list within one file-write cycle.
    struct Deny: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Deny an MCP tier (observe, adjust, or route)."
        )

        @Argument(help: "observe, adjust, or route.")
        var tier: TierArgument

        func run() throws {
            try ChangeCommand.run { state in MCPSettingsPlan.allow(tier.value, false, current: state.settings.mcp) }
        }
    }

    /// `ExpressibleByArgument` wrapper so ArgumentParser can validate the tier name and print a helpful error on
    /// a typo (`arlowe mcp allow routed` → "Please provide one of 'observe', 'adjust', or 'route'.").
    struct TierArgument: ExpressibleByArgument {
        let value: MCPSettings.Tier

        init?(argument: String) {
            guard let tier = MCPSettings.Tier(rawValue: argument.lowercased()) else { return nil }
            self.value = tier
        }

        static var allValueStrings: [String] { MCPSettings.Tier.allCases.map(\.rawValue) }
    }
}
