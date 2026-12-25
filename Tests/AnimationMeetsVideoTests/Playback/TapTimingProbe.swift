import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// How long the audio taps' `process` takes, read offline and played, for
/// each sound effect alone and for a heavy project: every sound effect on
/// each of `TAP_TIMING_LAYERS` layers (8 by default). It prints each
/// run's distribution, longest calls (all of `process`, getting the
/// source audio, the effects), most frames asked for, and the worst share
/// of a buffer's own length a call took, over 100% being a call that
/// would put playback behind. Measurements on this machine and these
/// workloads, not a bound (F131, code-review-notes.md). Run alone, since
/// it resets the shared counts; build optimized to measure as shipped:
///
///     TAP_TIMING=1 swift test -c release -Xswiftc -enable-testing --filter TapTimingProbe
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TAP_TIMING"] != nil))
struct TapTimingProbe {
    static let effects: [EffectKind] = [.equalizer, .compressor, .limiter, .voiceIsolation, .vocalRemoval]

    static func project(seconds: Double, layers: Int, effects: [EffectKind]) throws -> (EditingProject, [URL]) {
        var tones: [URL] = []
        var project = EditingProject.empty
        for layer in 0..<layers {
            let tone = try AudioMixSupport.tone(frequency: 220 * Double(layer + 1), amplitude: 0.1, seconds: seconds)
            tones.append(tone)
            let media = MediaClip(
                name: "Tone \(layer)", kind: .audio, url: tone, duration: CMTime(seconds: seconds, preferredTimescale: 48_000),
                frameRate: 0, colorSpace: .rec709, codecName: "PCM", hasAudio: true
            )
            let imported = project.importClip(media, intoTimeline: project.rootTimelineID)
            let ids = try #require(imported)
            for effect in effects { _ = project.addEffect(effect, toClip: ids.clipID, in: project.rootTimelineID) }
        }
        return (project, tones)
    }

    private func report(_ label: String) {
        print("TapTimingProbe: \(label): \(AudioTapCounts.shared.snapshot)")
    }

    /// Offline, then played for `playing` seconds if there is somewhere to
    /// play.
    private func measure(_ label: String, layers: Int, effects: [EffectKind], playing: Double) async throws {
        let (project, tones) = try Self.project(seconds: 10, layers: layers, effects: effects)
        defer { for tone in tones { try? FileManager.default.removeItem(at: tone) } }

        AudioTapCounts.shared.reset()
        _ = try await AudioMixSupport.loudest(of: project)
        report("\(label), offline")
        #expect(AudioTapCounts.shared.snapshot.violations == 0)

        guard !AudioDevices.outputs().isEmpty else { return }
        AudioTapCounts.shared.reset()
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let item = AVPlayerItem(asset: composed.composition)
        item.audioMix = composed.audioMix(curves: MixCurves(MixCurves.of(project)), meter: MixLevelMeter())
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        player.play()
        try await Task.sleep(for: .seconds(playing)) // real time: a probe: plays for the time it measures
        player.pause()
        player.replaceCurrentItem(with: nil)
        try await Task.sleep(for: .milliseconds(200)) // real time: a gated probe: lets the last taps' callbacks end before the report
        report("\(label), playing")
        #expect(AudioTapCounts.shared.snapshot.violations == 0)
    }

    @Test func eachSoundEffectAlone() async throws {
        try await measure("no effect", layers: 1, effects: [], playing: 3)
        for effect in Self.effects {
            try await measure(effect.rawValue, layers: 1, effects: [effect], playing: 3)
        }
    }

    @Test func aHeavyProject() async throws {
        let layers = max(1, Int(ProcessInfo.processInfo.environment["TAP_TIMING_LAYERS"] ?? "") ?? 8)
        try await measure("\(layers) layers, every sound effect", layers: layers, effects: Self.effects, playing: 5)
    }
}
