import Darwin
import Testing
@testable import AnimationMeetsVideo

/// Prints what the audio taps counted over the whole run as its process
/// exits, so a run of the suite says whether its ordinary playback,
/// export, cancellation and swap tests took any defensive branch (a
/// leaked epoch or context, a rejected `process`, a silenced buffer):
/// none should, outside the gated suites that hold taps on purpose (F131,
/// code-review-notes.md). Look for "AudioTapCounts at exit" in the log.
@Suite struct TapCountsAtExit {
    private static let registration: Void = {
        atexit {
            fputs("AudioTapCounts at exit: \(AudioTapCounts.shared.snapshot)\n", stderr)
        }
    }()

    @Test func theCountsAreReportedAtExit() {
        _ = Self.registration
    }
}
