import ArloweContracts
import Foundation
import Testing

/// Starting the app and waiting for it, played with closures: no socket, no real app, no real waiting.
struct AppConnectionTests {
    static let stateJSON = try! JSONEncoder().encode(API.State.fixture(version: "0.5.0"))

    /// A connection whose fetches answer in turn from `answers` (the last one repeats), on a fake clock that each
    /// sleep moves forward.
    final class Script {
        var answers: [Result<Data, APIClient.Failure>]
        var fetches = 0
        var launches = 0
        var notes: [String] = []
        var clock = Date(timeIntervalSince1970: 0)

        init(_ answers: [Result<Data, APIClient.Failure>]) {
            self.answers = answers
        }

        var connection: AppConnection {
            AppConnection(
                fetch: { () throws(APIClient.Failure) -> Data in
                    self.fetches += 1
                    let answer = self.answers.count > 1 ? self.answers.removeFirst() : self.answers[0]
                    return try answer.get()
                },
                launchApp: { self.launches += 1 },
                sleep: { self.clock += $0 },
                now: { self.clock },
                notify: { self.notes.append($0) }
            )
        }
    }

    @Test func aRunningAppAnswersWithoutAStart() throws {
        let script = Script([.success(Self.stateJSON)])
        let fetched = try script.connection.state(startingApp: true)
        #expect(fetched.state.version == "0.5.0")
        #expect(fetched.json == Self.stateJSON)
        #expect(script.launches == 0)
        #expect(script.notes.isEmpty)
    }

    @Test func statusNeverStartsTheApp() {
        let script = Script([.failure(.notRunning)])
        #expect(throws: CLIError.notRunning) { try script.connection.state(startingApp: false) }
        #expect(script.launches == 0)
    }

    @Test func otherCommandsStartItAndWaitUntilItAnswers() throws {
        let script = Script([.failure(.notRunning), .failure(.notRunning), .failure(.notRunning),
                             .success(Self.stateJSON)])
        let fetched = try script.connection.state(startingApp: true)
        #expect(fetched.state.version == "0.5.0")
        #expect(script.launches == 1)
        #expect(script.fetches == 4)
        #expect(script.notes == ["Starting Arlowe Audio Router…"])
    }

    @Test func anAppThatNeverAnswersTimesOutAfterFiveSeconds() {
        let script = Script([.failure(.notRunning)])
        #expect(throws: CLIError.couldNotStart("it didn't answer within 5 seconds")) {
            try script.connection.state(startingApp: true)
        }
        #expect(script.launches == 1)
        #expect(script.clock.timeIntervalSince1970 >= 5)
        #expect(script.clock.timeIntervalSince1970 < 5.2)  // gave up right after the deadline
    }

    @Test func aFailureWhileWaitingIsReportedAsIs() {
        let script = Script([.failure(.notRunning), .failure(.transport("no answer"))])
        #expect(throws: APIClient.Failure.transport("no answer")) { try script.connection.state(startingApp: true) }
    }

    @Test func otherFailuresDontStartTheApp() {
        let script = Script([.failure(.api(status: 500, code: "shutting_down", message: "The helper is quitting"))])
        #expect(throws: APIClient.Failure.api(status: 500, code: "shutting_down", message: "The helper is quitting")) {
            try script.connection.state(startingApp: true)
        }
        #expect(script.launches == 0)
    }

    @Test func aLaunchThatFailsIsCouldNotStart() {
        struct OpenFailed: Error {}
        var connection = Script([.failure(.notRunning)]).connection
        connection.launchApp = { throw OpenFailed() }
        connection.notify = { _ in }
        #expect(throws: CLIError.couldNotStart("OpenFailed()")) { try connection.state(startingApp: true) }
    }

    @Test func anAnswerThatIsntAStateIsAFailure() {
        let script = Script([.success(Data(#"{"ok":true}"#.utf8))])
        #expect {
            try script.connection.state(startingApp: true)
        } throws: { error in
            guard case .failed(let message) = error as? CLIError else { return false }
            return message.hasPrefix("Arlowe Audio Router answered something unexpected")
        }
    }
}

struct AppLocatorTests {
    @Test func theToolFindsTheAppItLivesIn() {
        let tool = URL(filePath: "/Applications/Arlowe.app/Contents/Helpers/arlowe-cli")
        #expect(AppLocator.enclosingApp(ofExecutable: tool)?.path == "/Applications/Arlowe.app")
    }

    @Test func aToolOutsideAnAppHasNone() {
        #expect(AppLocator.enclosingApp(ofExecutable: URL(filePath: "/Users/me/build/Products/Debug/arlowe-cli")) == nil)
        #expect(AppLocator.enclosingApp(ofExecutable: URL(filePath: "/usr/local/bin/arlowe")) == nil)
        // Right folders, but not a .app.
        #expect(AppLocator.enclosingApp(ofExecutable: URL(filePath: "/x/Arlowe/Contents/Helpers/arlowe-cli")) == nil)
    }

    @Test func openStartsThatCopyOrFallsBackToTheBundleID() {
        #expect(AppLocator.openArguments(app: URL(filePath: "/Applications/Arlowe.app"))
            == ["-g", "/Applications/Arlowe.app"])
        #expect(AppLocator.openArguments(app: nil) == ["-g", "-b", "com.tommyk.Arlowe"])
    }
}
