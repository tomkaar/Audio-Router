import ArloweCore
import Foundation
import Observation

/// The `GET /v1/events` stream: `event: state` with the full `/v1/state` JSON, once on connect and then after every
/// change, to every subscriber.
///
/// **How it notices changes:** the same trick as AppModel's reconcile. `snapshot()` (the state, encoded) runs inside
/// `withObservationTracking`, so every observable value it reads (rules, statuses, devices, apps, permission, the
/// system volume) is tracked; the first change to any of them calls `onChange`, which schedules the next round. A
/// burst of changes in one main-actor turn becomes one round.
///
/// **Only real changes are sent:** tracking fires on any assignment to a property the state reads, and not every one
/// changes the JSON (a process list that changed only in a field the API doesn't show, for instance). Each round
/// compares the encoded bytes with the last ones sent.
///
/// **Slow clients:** each subscriber's stream buffers only the newest event (`.bufferingNewest(1)`). Every event is a
/// complete state, so one that couldn't be delivered yet is simply replaced by the next.
///
/// **Costs nothing when idle:** tracking runs only while someone is subscribed. When the last subscriber leaves, the
/// next round sees nobody and doesn't re-arm.
@MainActor
final class StateEvents {
    private let snapshot: @MainActor () -> Data
    private var subscribers: [UUID: AsyncStream<String>.Continuation] = [:]
    /// The last state sent, encoded; nil while not tracking.
    private var lastSent: Data?
    private var isTracking = false

    var subscriberCount: Int { subscribers.count }
    /// Events broadcast after a change (not counting the catch-up event a new subscriber gets). For tests and logs.
    private(set) var changesSent = 0

    /// `snapshot` returns the state as JSON. It must be compact (one line): SSE data can't contain a newline.
    init(snapshot: @escaping @MainActor () -> Data) {
        self.snapshot = snapshot
    }

    /// A new subscriber's stream. Its first event is the current state. Cancelling the stream (the server does when
    /// the client hangs up) unsubscribes.
    func subscribe() -> AsyncStream<String> {
        let (stream, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            // Called on whatever thread ended the stream.
            Task { @MainActor in self?.unsubscribe(id) }
        }
        subscribers[id] = continuation
        Log.api.info("Event stream subscriber added (\(self.subscribers.count) now)")

        if isTracking, let lastSent {
            continuation.yield(Self.event(lastSent))   // already tracking: catch this one up
        } else {
            track()                                    // the first subscriber: start, which sends to it
        }
        return stream
    }

    /// Ends every stream (when the app quits).
    func finishAll() {
        subscribers.values.forEach { $0.finish() }
        subscribers = [:]
    }

    private func unsubscribe(_ id: UUID) {
        guard subscribers.removeValue(forKey: id) != nil else { return }
        Log.api.info("Event stream subscriber left (\(self.subscribers.count) now)")
    }

    /// One round: read the state under tracking, send it if it changed, re-arm. Stops when nobody is listening.
    private func track() {
        guard !subscribers.isEmpty else {
            isTracking = false
            lastSent = nil
            return
        }
        isTracking = true
        let data = withObservationTracking {
            snapshot()
        } onChange: { [weak self] in
            // Runs before the change is applied, possibly not on the main actor: hop, and read in the next turn.
            Task { @MainActor in self?.track() }
        }
        guard data != lastSent else { return }
        lastSent = data
        changesSent += 1
        let event = Self.event(data)
        subscribers.values.forEach { $0.yield(event) }
    }

    private static func event(_ data: Data) -> String {
        HTTPResponse.event("state", data: String(decoding: data, as: UTF8.self))
    }
}
