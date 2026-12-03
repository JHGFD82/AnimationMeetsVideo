import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Swaps player items whose sound runs through the mix's taps while the
/// player plays, as every edit during playback does
/// (`PlaybackModel.swift`, a swap while playing), to look for F131's
/// crash inside AudioToolbox outside the Thread Sanitizer
/// (code-review-notes.md). Runs only with `PLAYER_SWAP_STRESS` set, to
/// how many swaps to make (200 by default), and only with somewhere to
/// play; it plays silently and asserts that it gets through and that no
/// tap's callbacks overlapped or ran out of order.
///
///     PLAYER_SWAP_STRESS=500 swift test --filter TappedItemSwapStress
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PLAYER_SWAP_STRESS"] != nil && !AudioDevices.outputs().isEmpty))
struct TappedItemSwapStress {
    @Test func swappingTappedItemsWhilePlaying() async throws {
        let swaps = max(1, Int(ProcessInfo.processInfo.environment["PLAYER_SWAP_STRESS"] ?? "") ?? 200)
        let tone = try AudioMixSupport.tone(frequency: 440, seconds: 10)
        defer { try? FileManager.default.removeItem(at: tone) }
        var (project, clipID, _) = try AudioMixSupport.project(playing: tone, seconds: 10)
        // An effect, so the taps run Audio Units as well as gains.
        _ = project.addEffect(.compressor, toClip: clipID, in: project.rootTimelineID)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))

        let player = AVPlayer()
        player.volume = 0
        for swap in 0..<swaps {
            let item = AVPlayerItem(asset: composed.composition)
            item.audioMix = composed.audioMix(curves: curves, meter: MixLevelMeter())
            // As `PlaybackModel` swaps while playing: stopped, replaced, on.
            player.rate = 0
            player.replaceCurrentItem(with: item)
            player.play()
            try await Task.sleep(for: .milliseconds(10 + (swap * 37) % 90)) // real time: a stress probe: plays each item for a varying while
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        try await Task.sleep(for: .milliseconds(200)) // real time: a gated probe: lets the last taps' callbacks end before the counts are read
        // No tap of any item, old or new, ran a callback over another or
        // outside its prepared epoch (`AudioTapLifecycle`): what the
        // Thread Sanitizer's suppressions take on trust.
        let counts = AudioTapCounts.shared.snapshot
        print("TappedItemSwapStress: \(swaps) swaps; \(counts)")
        #expect(counts.violations == 0, "\(counts)")
        // Nor took a defensive branch: an epoch leaked, a buffer silenced.
        #expect(counts.leakedEpochs == 0 && counts.silencedBuffers == 0, "\(counts)")
    }
}
