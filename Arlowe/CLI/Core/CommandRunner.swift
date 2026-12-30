import ArgumentParser
import ArloweContracts

/// Wraps a command's work so every failure ends the same way: its message on stderr, its exit code.
///
/// ArgumentParser would print any other error as "Error: …" too, but always with exit code 1. Throwing `ExitCode`
/// after printing the message ourselves is how a command picks its own code.
enum CommandRunner {
    static func run(_ work: () throws -> Void) throws {
        do {
            try work()
        } catch let error as CLIError {
            Terminal.printError(error.message)
            throw ExitCode(error.exitCode)
        } catch let error as APIClient.Failure {
            Terminal.printError(error == .notRunning ? CLIError.notRunning.message : "Error: \(error.description)")
            throw ExitCode.failure
        }
    }
}
