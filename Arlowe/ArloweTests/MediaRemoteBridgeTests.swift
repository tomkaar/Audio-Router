import Foundation
import Testing
@testable import Arlowe

/// Runs the real library from the built app, in a real perl. What plays on this Mac is unknown, so only the shape of
/// the first line is checked.
@Suite struct MediaRemoteBridgeTests {
    @Test(.timeLimit(.minutes(1)))
    func printsThePlayersAndEndsWithItsInput() async throws {
        let libraryURL = try #require(MediaRemoteBridgeProcess.libraryURL)
        try #require(FileManager.default.fileExists(atPath: libraryURL.path(percentEncoded: false)))

        let process = MediaRemoteBridgeProcess.make(libraryURL: libraryURL)
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        let line = try #require(try await lines.next())
        let message = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(message["players"] is [[String: Any]])

        try input.fileHandleForWriting.close()
        while try await lines.next() != nil {}  // the output ends when the process does
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
