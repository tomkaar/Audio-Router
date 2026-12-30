import Darwin
import Testing
@testable import Arlowe
@testable import ArloweAudio

struct ProcessLookupTests {
    @Test func readsOurOwnProcessName() {
        #expect(ProcessLookup.name(of: getpid()) == "Arlowe")
    }

    @Test func goneProcessHasNoName() {
        #expect(ProcessLookup.name(of: 999_999) == nil)
    }

    /// Who is responsible for the test host depends on how it was launched (itself, or the test runner), so we don't
    /// assert a specific PID. What must hold: the private symbol resolves and the answer is a live process.
    @Test func responsibleLookupReturnsALiveProcess() {
        let responsible = ProcessLookup.responsiblePID(for: getpid())
        #expect(responsible > 0)
        #expect(ProcessLookup.name(of: responsible) != nil)
    }
}
