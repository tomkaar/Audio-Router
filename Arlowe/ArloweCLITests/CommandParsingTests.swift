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

struct AppCommandParsingTests {
    @Test func volumeTakesAPercent() throws {
        let volume = try #require(try ArloweCommand.parseAsRoot(["apps", "volume", "Spotify", "50%"]) as? Apps.Volume)
        #expect(volume.app == "Spotify" && volume.volume.fraction == 0.5)
        #expect(Percent(argument: "100")?.value == 100)
        #expect(Percent(argument: "101") == nil)
        #expect(Percent(argument: "-1") == nil)
        #expect(Percent(argument: "loud") == nil)
    }

    @Test(arguments: [["apps", "volume", "Spotify", "150"], ["apps", "volume", "Spotify", "50", "--device", "x", "--all"],
                      ["apps", "route", "Spotify"]])
    func badUsageIs64(arguments: [String]) {
        do {
            _ = try ArloweCommand.parseAsRoot(arguments)
            Issue.record("parsed \(arguments)")
        } catch {
            #expect(ArloweCommand.exitCode(for: error).rawValue == 64)
        }
    }

    @Test func routeAndUnroute() throws {
        let route = try #require(try ArloweCommand.parseAsRoot(["apps", "route", "Spotify", "AirPods Pro", "--add"]) as? Apps.Route)
        #expect(route.device == "AirPods Pro" && route.add)
        let unroute = try #require(try ArloweCommand.parseAsRoot(["apps", "unroute", "spot", "--device", "desk"]) as? Apps.Unroute)
        #expect(unroute.device == "desk")
    }

    @Test func notFoundAndAmbiguousAreExit2() {
        #expect(CLIError.notFound("x").exitCode == 2)
        #expect(CLIError.ambiguous("x").exitCode == 2)
    }
}
