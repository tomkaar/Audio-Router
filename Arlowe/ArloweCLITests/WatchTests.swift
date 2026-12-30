import Foundation
import Testing
@testable import ArloweContracts

/// `arlowe watch` (step 15.5): reading the stream's bytes, and the frames.
struct EventStreamReaderTests {
    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nConnection: close\r\n\r\n"

    @Test func eventsAfterTheHeadEvenWhenChunksSplitAnywhere() {
        var reader = EventStreamReader()
        let all = Data((head + "event: state\ndata: {\"a\":1}\n\n: keep-alive\n\nevent: state\ndata: {\"a\":2}\n\n").utf8)
        var events: [ServerSentEventParser.Event] = []
        for index in stride(from: 0, to: all.count, by: 7) {  // 7-byte chunks: splits the head and the lines
            events += reader.append(all[index..<min(index + 7, all.count)])
        }
        #expect(reader.status == 200)
        #expect(events == [.init(name: "state", data: #"{"a":1}"#), .init(name: "state", data: #"{"a":2}"#)])
        #expect(reader.refusal(closed: true) == nil)
    }

    @Test func anErrorAnswerIsKeptWhole() {
        var reader = EventStreamReader()
        let body = #"{"error":{"code":"not_found","message":"No route"}}"#
        let answer = "HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n"
        #expect(reader.append(Data((answer + body.prefix(10)).utf8)).isEmpty)
        #expect(reader.status == 404)
        #expect(reader.refusal(closed: false) == nil)  // still arriving
        #expect(reader.append(Data(body.dropFirst(10).utf8)).isEmpty)
        #expect(reader.refusal(closed: false) == .init(status: 404, body: Data(body.utf8)))
    }

    @Test func nothingBeforeTheHeadIsComplete() {
        var reader = EventStreamReader()
        #expect(reader.append(Data("HTTP/1.1 200 OK\r\n".utf8)).isEmpty)
        #expect(reader.status == nil)
    }
}

struct WatchViewTests {
    let state = API.State.fixture(version: CLIVersion.current)
    let time = Calendar.current.date(bySettingHour: 14, minute: 2, second: 3, of: Date())!

    @Test func inATerminalEachFrameClearsTheScreen() {
        let frame = WatchView.frame(state, at: time, redraw: true, style: .plain)
        #expect(frame.hasPrefix(WatchView.clearScreen + "Arlowe Audio Router"))
        #expect(frame.hasSuffix("\n\nUpdated 14:02:03 · Ctrl-C to stop\n"))
    }

    @Test func inAPipeFramesFollowEachOtherWithTheirTime() {
        let frame = WatchView.frame(state, at: time, redraw: false, style: .plain)
        #expect(frame.hasPrefix("--- 14:02:03\nArlowe Audio Router"))
        #expect(frame.hasSuffix("\n\n"))
        #expect(!frame.contains("\u{1B}"))
    }

    @Test func redrawKeepsOnlyTheCliControlCodes() {
        let state = API.State.fixture(version: CLIVersion.current, systemVolume: API.SystemVolume(
            deviceUID: "desk", deviceName: "Desk\u{1B}", volume: 0.4, muted: false))
        let frame = WatchView.frame(state, at: time, redraw: true, style: .plain)
        #expect(frame.hasPrefix(WatchView.clearScreen))
        let content = frame.dropFirst(WatchView.clearScreen.count)
        #expect(content.contains(#"Desk\u{1B} 40%"#))
        #expect(!content.contains("\u{1B}"))
    }

    @Test func parsingAndTheExitCodeWhenTheAppQuits() throws {
        #expect((try ArloweCommand.parseAsRoot(["watch", "--json"]) as? Watch)?.json == true)
        #expect(CLIError.stopped.exitCode == 3)
        #expect(CLIError.stopped.message == "Arlowe Audio Router stopped.")
    }
}
