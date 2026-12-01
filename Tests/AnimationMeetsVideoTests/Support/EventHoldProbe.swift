import Foundation
import Testing

extension EventSuites {
/// An event test that keeps its turn for `EVENT_HOLD_PROBE` seconds, as
/// one losing a click did for its two-minute wait (code-review-notes.md,
/// F4), to try whether the rest of a whole-suite event run goes on
/// meanwhile. When the event tests queued behind it held the run's
/// parallel places, nothing else finished and the runner stopped the run
/// as hung; with the event suites inside `EventSuites` the others keep
/// finishing and the run passes. Gated, since it only waits:
///
///     UI_EVENTS=1 EVENT_HOLD_PROBE=90 STALL_SECONDS=60 scripts/run-tests.sh
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["EVENT_HOLD_PROBE"] != nil), .eventsOneAtATime)
struct EventHoldProbe {
    @Test func keepsItsTurn() async throws {
        let seconds = Int(ProcessInfo.processInfo.environment["EVENT_HOLD_PROBE"] ?? "") ?? 90
        try await Task.sleep(for: .seconds(seconds)) // real time: stands in for an event test's wait running out.
    }
}
}
