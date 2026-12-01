import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How long the taps' `process` calls take against their buffers' length,
/// counted for each mix read (`AudioMixFaults.timing`) and process-wide
/// (`AudioTapCounts`): how near an export came to the hold that has
/// AudioToolbox unprepare a tap under its call, and crash with two tapped
/// tracks (F131, code-review-notes.md).
@Suite struct AudioMixTimingTests {
    final class Probe {}

    @Test func eachCallIsCountedAgainstItsBuffersLength() {
        let counts = AudioTapCounts(), faults = AudioMixFaults()
        let tap = AudioTapLifecycle<Probe>(counts: counts, faults: faults)
        // 4,096 frames at 48 kHz last 85.3 ms.
        tap.budgeted(10_000_000, frames: 4096, sampleRate: 48_000)
        tap.budgeted(60_000_000, frames: 4096, sampleRate: 48_000)
        tap.budgeted(200_000_000, frames: 4096, sampleRate: 48_000)
        // Nothing to measure against: not counted.
        tap.budgeted(200_000_000, frames: 0, sampleRate: 48_000)
        tap.budgeted(200_000_000, frames: 4096, sampleRate: 0)

        let timing = faults.timing
        #expect(timing.processes == 3)
        #expect(timing.overHalf == 2)
        #expect(timing.overWhole == 1)
        #expect(abs(timing.worst - 200_000_000 / (4096 / 48_000 * 1e9)) < 1e-5, "\(timing)")
        let snapshot = counts.snapshot
        #expect(snapshot.overHalfBudget == 2)
        #expect(snapshot.overWholeBudget == 1)
        #expect(abs(snapshot.worstBudget - timing.worst) < 1e-5)
    }

    /// A read through the app's taps counts its calls for the mix it was
    /// read through.
    @Test func aReadThroughTheMixCountsItsCalls() async throws {
        let tone = try AudioMixSupport.tone(frequency: 440, amplitude: 0.25, seconds: 2)
        defer { try? FileManager.default.removeItem(at: tone) }
        let (project, _, _) = try AudioMixSupport.project(playing: tone, seconds: 2)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let faults = AudioMixFaults()
        let mix = composed.audioMix(curves: MixCurves(MixCurves.of(project)), faults: faults)
        let handed = HandedOver(value: (composed, mix))
        let read = await withCheckedContinuation { continuation in
            // Off the cooperative pool: the read blocks while it reads.
            DispatchQueue(label: "AudioMixTimingTests.read").async {
                let (composed, mix) = handed.value
                let tracks = composed.composition.tracks(withMediaType: .audio)
                continuation.resume(returning: MixReading.read(composed.composition, tracks: tracks, audioMix: mix, from: 0, duration: 2, sampleRate: 48_000) != nil)
            }
        }
        #expect(read)
        let timing = faults.timing
        // Two seconds at 48 kHz in buffers of at most 4,096 frames.
        #expect(timing.processes >= 24, "\(timing)")
        #expect(timing.worst > 0, "\(timing)")
    }
}
