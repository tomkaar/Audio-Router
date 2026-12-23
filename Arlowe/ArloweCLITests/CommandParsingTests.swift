import ArgumentParser
import Testing

/// The command line itself: what parses into what, and the exit code of what doesn't.
struct CommandParsingTests {
    @Test func statusTakesJSON() throws {
        let status = try #require(try ArloweCommand.parseAsRoot(["status", "--json"]) as? Status)
        #expect(status.output.json)
    }

    @Test func listsTakeAllAndJSON() throws {
        let apps = try #require(try ArloweCommand.parseAsRoot(["apps", "list", "--all", "--json"]) as? Apps.List)
        #expect(apps.all && apps.output.json)
        let devices = try #require(try ArloweCommand.parseAsRoot(["devices", "list"]) as? Devices.List)
        #expect(!devices.all && !devices.output.json)
    }

    @Test func anUnknownSubcommandIsAUsageError() {
        do {
            _ = try ArloweCommand.parseAsRoot(["apps", "lst"])
            Issue.record("parsed")
        } catch {
            #expect(ArloweCommand.exitCode(for: error).rawValue == 64)
        }
    }

    @Test func exitCodesFollowTheDecision() {
        #expect(CLIError.notRunning.exitCode == 3)
        #expect(CLIError.couldNotStart("x").exitCode == 1)
        #expect(CLIError.failed("x").exitCode == 1)
        #expect(CLIError.notRunning.message == "Arlowe Audio Router isn't running.")
    }
}
