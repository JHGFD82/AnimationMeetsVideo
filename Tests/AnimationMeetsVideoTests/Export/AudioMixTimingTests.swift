import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How long the taps' `process` calls take against their buffers' length,
/// counted process-wide (`AudioTapCounts`): how near playback comes to
/// falling behind, and to the hold that has AudioToolbox unprepare an
/// offline tap under its call, and crash with two tapped tracks (F131,
/// code-review-notes.md).
@Suite struct AudioMixTimingTests {
    final class Probe {}

    @Test func eachCallIsCountedAgainstItsBuffersLength() {
        let counts = AudioTapCounts()
        let tap = AudioTapLifecycle<Probe>(counts: counts)
        // 4,096 frames at 48 kHz last 85.3 ms.
        tap.budgeted(10_000_000, frames: 4096, sampleRate: 48_000)
        tap.budgeted(60_000_000, frames: 4096, sampleRate: 48_000)
        tap.budgeted(200_000_000, frames: 4096, sampleRate: 48_000)
        // Nothing to measure against: not counted.
        tap.budgeted(200_000_000, frames: 0, sampleRate: 48_000)
        tap.budgeted(200_000_000, frames: 4096, sampleRate: 0)

        let snapshot = counts.snapshot
        #expect(snapshot.overHalfBudget == 2)
        #expect(snapshot.overWholeBudget == 1)
        #expect(abs(snapshot.worstBudget - 200_000_000 / (4096 / 48_000 * 1e9)) < 1e-5, "\(snapshot.worstBudget)")
    }
}
