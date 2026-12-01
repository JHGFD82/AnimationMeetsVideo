import Dispatch
import Foundation
import Testing

/// A test that never ends, for trying `scripts/run-tests.sh`'s watchdog
/// (code-review-notes.md, F148) and the commit hook's deadline (F150).
/// Gated by `RUNNER_HANG`, since it waits for good. Run alone (the
/// first command below), no test has finished when the run stops; with
/// the test that passes at once, as in F148, where 20 cases had passed
/// before a hang and the log was still empty. (A test skipped by its gate
/// reports as finished, so the two are chosen by filter, not by gate.)
///
///     RUNNER_HANG=1 FIRST_STALL_SECONDS=20 scripts/run-tests.sh --filter 'RunnerHangProbe/waitsForGood'
///     RUNNER_HANG=1 STALL_SECONDS=20 scripts/run-tests.sh --filter RunnerHangProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["RUNNER_HANG"] != nil))
struct RunnerHangProbe {
    @Test func passesAtOnce() {}

    /// Blocks its thread on a semaphore nobody signals, until the runner
    /// stops the process.
    @Test func waitsForGood() {
        DispatchSemaphore(value: 0).wait()
    }
}
