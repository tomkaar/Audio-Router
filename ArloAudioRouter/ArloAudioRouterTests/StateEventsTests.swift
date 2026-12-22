import Foundation
import Observation
import Testing
@testable import ArloAudioRouter

/// Something observable to stand in for the app's state.
@MainActor @Observable
private final class Source {
    var value = 0
    /// Read by the snapshot but not part of its output: changing it must not produce an event.
    var noise = 0
}

@MainActor
struct StateEventsTests {
    private let source = Source()
    private let events: StateEvents

    init() {
        let source = source
        events = StateEvents {
            _ = source.noise
            return Data(#"{"v":\#(source.value)}"#.utf8)
        }
    }

    private func state(_ value: Int) -> String { "event: state\ndata: {\"v\":\(value)}\n\n" }

    @Test func aSubscriberGetsTheStateAtOnceThenEveryChange() async {
        var iterator = events.subscribe().makeAsyncIterator()
        #expect(await iterator.next() == state(0))
        source.value = 1
        #expect(await iterator.next() == state(1))
        source.value = 2
        #expect(await iterator.next() == state(2))
    }

    @Test func changesThatDoNotChangeTheJSONSendNothing() async throws {
        var iterator = events.subscribe().makeAsyncIterator()
        _ = await iterator.next()
        source.noise = 1
        try await Task.sleep(for: .milliseconds(50))    // let the round run
        #expect(events.changesSent == 1)                 // only the first state
        source.value = 1
        #expect(await iterator.next() == state(1))
    }

    @Test func aLateSubscriberIsCaughtUpAndEveryoneGetsChanges() async {
        var first = events.subscribe().makeAsyncIterator()
        _ = await first.next()
        source.value = 1
        _ = await first.next()

        var second = events.subscribe().makeAsyncIterator()
        #expect(await second.next() == state(1))
        source.value = 2
        #expect(await first.next() == state(2))
        #expect(await second.next() == state(2))
    }

    @Test func cancellingUnsubscribesAndIdleMeansNoTracking() async throws {
        let stream = events.subscribe()
        let reader = Task { for await _ in stream {} }
        #expect(events.subscriberCount == 1)
        reader.cancel()
        try await waitUntil { events.subscriberCount == 0 }

        let sent = events.changesSent
        source.value = 5
        try await Task.sleep(for: .milliseconds(50))
        #expect(events.changesSent == sent)              // nobody listening: nothing computed or sent
    }

    @Test func finishAllEndsEveryStream() async {
        var iterator = events.subscribe().makeAsyncIterator()
        _ = await iterator.next()
        events.finishAll()
        #expect(await iterator.next() == nil)
    }
}
