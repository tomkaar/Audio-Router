import ArgumentParser
import Testing

// No `@testable import`: this bundle compiles CLI/ (minus main.swift) and Shared/ itself, so their types are its own.

struct ArloweCommandTests {
    @Test func theToolIsCalledArlowe() {
        #expect(ArloweCommand.configuration.commandName == "arlowe")
        #expect(ArloweCommand.helpMessage().contains("USAGE: arlowe"))
    }

    @Test func versionIsBuiltIn() {
        // A CleanExit: ArgumentParser prints the version and exits 0. (`--help` isn't tested this way: parsing it
        // returns ArgumentParser's own help command instead of throwing; its text is checked above.)
        #expect(ArloweCommand.exitCode(for: catchingError { try ArloweCommand.parseAsRoot(["--version"]) }) == .success)
    }

    @Test func anUnknownOptionIsAUsageError() {
        // 64, EX_USAGE: what scripts get for a typo (decision Q19).
        let error = catchingError { try ArloweCommand.parseAsRoot(["--nope"]) }
        #expect(ArloweCommand.exitCode(for: error) == .validationFailure)
        #expect(ArloweCommand.exitCode(for: error).rawValue == 64)
    }

    @Test(arguments: [CompletionShell.zsh, .bash, .fish])
    func completionScriptsNameTheCommandArlowe(shell: CompletionShell) {
        // Completion is keyed on the typed name, not on the file name arlowe-cli.
        let script = ArloweCommand.completionScript(for: shell)
        #expect(script.contains("arlowe"))
        #expect(!script.contains("arlowe-cli"))
    }

    @Test func theVersionComesFromTheInfoPlist() {
        #expect(CLIVersion.version(in: ["CFBundleShortVersionString": "0.5.0"]) == "0.5.0")
        #expect(CLIVersion.version(in: ["CFBundleShortVersionString": ""]) == "unknown")
        #expect(CLIVersion.version(in: nil) == "unknown")
    }

    private func catchingError(_ parse: () throws -> any ParsableCommand) -> any Error {
        do {
            _ = try parse()
            return CancellationError()  // parsed without error: the expectations above fail on it
        } catch {
            return error
        }
    }
}
