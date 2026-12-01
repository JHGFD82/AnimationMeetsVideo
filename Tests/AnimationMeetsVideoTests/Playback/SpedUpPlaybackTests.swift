import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Sped-up compressed sound as the viewer plays it, through a real player,
/// from the start and seeked into its stretch. Played from the file, it
/// doesn't stall as a read does (F147, code-review-notes.md) but goes
/// silent after its first buffer, from about 19 times at any rate tried,
/// with the clock running on; from the decoded copy
/// (`DecodedSoundCopies`) it is heard through. Plays silently, and only
/// on a machine with somewhere to play.
@Suite(.serialized, .enabled(if: !AudioDevices.outputs().isEmpty))
struct SpedUpPlaybackTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var sound: ExportReachTests.Sound
        /// Where the player is seeked to before playing.
        var from: Double
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        Case(name: "at thirty-two times, keeping pitch, from AAC, from the start",
             sound: ExportReachTests.Sound(tone: 64, speed: 3200, file: .aac), from: 0),
        Case(name: "at thirty-two times, keeping pitch, from AAC, seeked into the stretch",
             sound: ExportReachTests.Sound(tone: 64, speed: 3200, file: .aac), from: 1),
        Case(name: "at twenty-four times, changing pitch, from AAC at 16 kHz, seeked into the stretch",
             sound: ExportReachTests.Sound(tone: 48, speed: 2400, changesPitch: true, file: .aac16k), from: 1),
    ]

    /// The average level the meter saw over `range` of the timeline.
    private func average(_ meter: MixLevelMeter, over range: ClosedRange<Double>) -> Float {
        let steps = Array(stride(from: range.lowerBound, through: range.upperBound, by: 0.1))
        return steps.reduce(0) { $0 + meter.reading(at: $1, span: 5).rms.x } / Float(steps.count)
    }

    @MainActor @Test(arguments: cases)
    func spedUpCompressedSoundIsHeardThrough(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-sped-play-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // The tone plays over the timeline's first 2 s.
        let project = try await ExportReachTests.project(
            ExportReachTests.Case(name: test.name, sounds: [test.sound], heard: [0...2]), in: directory
        )
        let sounds = project.clips.filter { $0.kind == .audio }.compactMap(\.url)
        defer {
            for url in sounds {
                if let name = DecodedSoundCopies.cacheName(for: url) {
                    try? FileManager.default.removeItem(at: StereoProxies.folder.appending(path: name))
                }
            }
        }

        let composed = try await CompositionExporter.buildComposedTimeline(
            for: project, timelineID: project.rootTimelineID, forPreview: true
        )
        let meter = MixLevelMeter()
        let item = AVPlayerItem(asset: composed.composition)
        item.audioMix = composed.audioMix(curves: MixCurves(MixCurves.of(project)), meter: meter)
        let player = AVPlayer(playerItem: item)
        player.volume = 0
        let seek = CMTime(seconds: test.from, preferredTimescale: 48_000)
        let seeked = await player.seek(to: seek, toleranceBefore: .zero, toleranceAfter: .zero)
        #expect(seeked)
        player.play()
        // Played to 1.9 s, however long that takes: a busy machine starts
        // the player late.
        try await waitUntil("the player to reach 1.9 s", every: .milliseconds(50)) { player.currentTime().seconds >= 1.9 }
        player.pause()
        #expect(item.status != .failed, "\(String(describing: item.error))")

        // A 0.25 tone's rms is about 0.18; from the file, a buffer's worth
        // is heard and then nothing.
        let heard = average(meter, over: (test.from + 0.2)...1.8)
        #expect(heard > 0.12, "heard \(heard)")
    }
}
