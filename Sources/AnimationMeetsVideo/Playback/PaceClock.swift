import Foundation

/// The clock scrubbing is paced by and rests on: when each move was asked
/// for, and the waits for the moves to rest. The app's is the continuous
/// clock; a test's moves only when the test moves it, so its pace doesn't
/// depend on how busy the Mac is.
///
/// A wait is only ever until a deadline (`sleep(until:)`), taken by the
/// caller (`deadline(after:)`) when it asks, never by the waiting task
/// when it first runs. A task's body can start late, and its sleep, off
/// the main actor, later still, which once put a landing 100 ms past a
/// test clock that never moved again (F5 in docs/code-review-notes.md);
/// in the app it would land that much later than the rest.
struct PaceClock: Sendable {
    /// How long since the clock was made, exactly.
    let elapsed: @Sendable () -> Duration
    /// Waits until `elapsed()` reaches the deadline given; at once if it
    /// has.
    let sleep: @Sendable (_ until: Duration) async throws -> Void

    init<C: Clock>(_ clock: C) where C.Duration == Duration {
        let start = clock.now
        elapsed = { start.duration(to: clock.now) }
        sleep = { try await clock.sleep(until: start.advanced(by: $0), tolerance: nil) }
    }

    /// Made of its two parts, for a test to come between them.
    init(
        elapsed: @escaping @Sendable () -> Duration,
        sleep: @escaping @Sendable (_ until: Duration) async throws -> Void
    ) {
        self.elapsed = elapsed
        self.sleep = sleep
    }

    /// Now, in seconds since the clock was made.
    func now() -> Double { elapsed().seconds }

    /// The deadline `wait` from now, for a later `sleep(until:)`.
    func deadline(after wait: Duration) -> Duration { elapsed() + wait }
}

extension Duration {
    /// The duration in seconds.
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}
