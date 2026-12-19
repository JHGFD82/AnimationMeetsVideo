import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Reads of the mix as the scrubbers make them, ending inside sound played
/// faster than its source. AVFoundation hands such a read all but its last
/// frame and then never returns, and it can't be cancelled (F145,
/// code-review-notes.md): each range here did that on `MixReading.read`
/// before it read them from a copy drained where the read ends.
@Suite struct MixReadingTests {
    struct Range: Sendable, CustomTestStringConvertible {
        var speed: Double
        var changesPitch: Bool
        var from: Double
        var to: Double
        var file = ExportReachTests.FileFormat.float
        /// How long the clip plays in the timeline, from its start.
        var length = 2.0
        var testDescription: String {
            "\(Int(speed))% \(changesPitch ? "changing" : "keeping") pitch, \(from)–\(to) of \(length) s, \(file)"
        }
    }

    /// Every range here stalled on the old read: from F145's map of 2 s
    /// clips, and one of a 12 s clip.
    static let ranges: [Range] = [
        Range(speed: 200, changesPitch: true, from: 0, to: 0.1),
        Range(speed: 200, changesPitch: true, from: 0, to: 1.1),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5),
        Range(speed: 200, changesPitch: true, from: 1.0, to: 1.9),
        Range(speed: 200, changesPitch: true, from: 1.5, to: 1.6),
        Range(speed: 200, changesPitch: true, from: 1.9, to: 2.0),
        Range(speed: 400, changesPitch: true, from: 0.5, to: 1.5),
        Range(speed: 300, changesPitch: false, from: 0, to: 0.15),
        Range(speed: 400, changesPitch: false, from: 0, to: 0.8),
        Range(speed: 200, changesPitch: true, from: 0, to: 0.5, length: 12),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .aac),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .int16Mono44k),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .aac16k),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .opus),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .opusMPEG4),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .opusOgg),
        Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5, file: .opusMatroska),
        // Its file holds a second of the tone.
        Range(speed: 200, changesPitch: true, from: 0.1, to: 0.4, file: .ac3, length: 0.5),
    ]

    /// `MixReading.read` on a queue of its own, as the scrubbers call it:
    /// it blocks while it reads, and twenty cases blocking the cooperative
    /// pool at once left none of its threads for what the reads wait on,
    /// so every read stalled.
    private static func read(
        _ composed: ComposedTimeline, curves: MixCurves, from start: Double, duration: Double
    ) async -> (start: Double, left: [Float], right: [Float])? {
        let handed = HandedOver(value: (composed, curves))
        return await withCheckedContinuation { continuation in
            DispatchQueue(label: "MixReadingTests.read").async {
                let (composed, curves) = handed.value
                let read = MixReading.read(composed, curves: curves, from: start, duration: duration, sampleRate: 48_000)
                continuation.resume(returning: read)
            }
        }
    }

    private static func composed(_ range: Range, in directory: URL) async throws -> (ComposedTimeline, MixCurves) {
        let sound = ExportReachTests.Sound(tone: range.length * range.speed / 100, speed: range.speed, changesPitch: range.changesPitch, file: range.file)
        let project = try await ExportReachTests.project(ExportReachTests.Case(name: range.testDescription, sounds: [sound], heard: []), in: directory)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        return (composed, MixCurves(MixCurves.of(project)))
    }

    /// Where the clip's own source can't be found to cut with, the read
    /// goes on past the sound and the drain after it, and still gives what
    /// was asked for.
    @Test(arguments: [ranges[2], ranges[5], ranges[8]])
    func withoutItsSourceAReadGoesOnPastTheSoundAndEnds(_ range: Range) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-mixreading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var (composed, curves) = try await Self.composed(range, in: directory)
        for index in composed.audioTracks.indices { composed.audioTracks[index].sources = [] }
        let end = CMTime(seconds: range.to, preferredTimescale: 48_000)
        #expect(MixReading.drained(composed, endingAt: end).how == .readOn)
        let read = try #require(await Self.read(composed, curves: curves, from: range.from, duration: range.to - range.from))
        #expect(abs(Double(read.left.count) - (range.to - range.from) * 48_000) <= 1, "\(read.left.count) samples")
    }

    @Test(arguments: ranges)
    func aReadEndingInsideSpedUpSoundReturnsWhatItAskedFor(_ range: Range) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-mixreading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composed, curves) = try await Self.composed(range, in: directory)
        let rate = 48_000.0

        // Cut and drained with its own source, whatever the file.
        #expect(MixReading.drained(composed, endingAt: CMTime(seconds: range.to, preferredTimescale: 48_000)).how == .cut)
        let read = try #require(await Self.read(composed, curves: curves, from: range.from, duration: range.to - range.from))
        #expect(abs(read.start - range.from) < 1 / rate, "starts at \(read.start)")
        #expect(abs(Double(read.left.count) - (range.to - range.from) * rate) <= 1, "\(read.left.count) samples")

        // The sound a read running on past the sped-up sound gives, which
        // ends: the same to where the stage looks ahead past the read's
        // end, which is what differs. Changing pitch, it is the same to
        // within its last 10 ms; `.spectral` looks ahead further (its first
        // difference measured 35 to 40 ms from the end), and there is the
        // same loudness in another phase.
        let end = composed.composition.duration.seconds
        let whole = try #require(await Self.read(composed, curves: curves, from: range.from, duration: end - range.from))
        let count = min(read.left.count, whole.left.count)
        let tail = Int((range.changesPitch ? 0.01 : 0.05) * rate)
        var worst = 0.0
        for index in 0..<max(0, count - tail) {
            worst = max(worst, Double(max(abs(read.left[index] - whole.left[index]), abs(read.right[index] - whole.right[index]))))
        }
        // Keeping pitch, the stage's output wavers by a few ten-thousandths
        // with how the read is sliced, which a busy Mac changes: 0.0002 in
        // one whole-suite run. A quarter of an 8-bit level still tells a
        // wrong sample from it.
        let allowed = range.changesPitch ? 1e-4 : 1e-3
        #expect(worst <= allowed, "differs from a read running on by \(worst) before its last \(tail) samples")
        func level(_ samples: [Float]) -> Double {
            let last = samples.prefix(count).suffix(Int(0.1 * rate))
            return 20 * log10(max(1e-9, sqrt(last.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, last.count)))))
        }
        #expect(abs(level(read.left) - level(whole.left)) <= 1, "its last 100 ms at \(level(read.left)) dB against \(level(whole.left)) dB")
    }

    /// A read AVFoundation doesn't end is given up by its deadline, not
    /// waited on: the read through the stage that F145 found stalling,
    /// 0.5–1.5 s of a clip at 200% changing pitch. Whether it stalls on a
    /// given Mac varies (F166); the call returns by its deadline either
    /// way, and, when it didn't end, as nil, counted as left behind. No
    /// taps are in the mix, so none is left running.
    @Test func aReadThatDoesntEndIsLeftBehindByItsDeadline() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-mixreading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composed, _) = try await Self.composed(Range(speed: 200, changesPitch: true, from: 0.5, to: 1.5), in: directory)
        let mix = AVMutableAudioMix()
        mix.inputParameters = composed.audioTracks.map { entry in
            let parameters = AVMutableAudioMixInputParameters(track: entry.track)
            parameters.audioTimePitchAlgorithm = .varispeed
            return parameters
        }
        let deadline = 1.0
        let before = MixReading.abandonedReads
        let started = Date()
        let read = try await OffPool.run {
            MixReading.read(
                composed.composition, tracks: composed.composition.tracks(withMediaType: .audio), audioMix: mix,
                from: 0.5, duration: 1, sampleRate: 48_000, deadline: deadline
            ) != nil
        }
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed < deadline + 2, "returned after \(elapsed) s")
        if !read {
            #expect(MixReading.abandonedReads > before)
        }
    }

    /// A read past the timeline's end, as scrubbing near it makes, gives
    /// nothing from there: where the timeline ends in sped-up sound, nearly
    /// half of such reads went on for up to 80 ms with sound from before it
    /// (code-review-notes.md, F204).
    @Test func aReadPastTheEndGivesNothingFromThere() async throws {
        let url = try AudioMixSupport.tone(frequency: 440, seconds: 4)
        defer { try? FileManager.default.removeItem(at: url) }
        var (project, clipID, _) = try AudioMixSupport.project(playing: url, seconds: 4)
        project.editClip(clipID, in: project.rootTimelineID) { clip in
            clip.time.speed = AnimatedValue(200)
            clip.time.sound = .changePitch
        }
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        #expect(composed.composition.duration.seconds == 2)
        for _ in 0..<15 {
            let read = try #require(await Self.read(composed, curves: curves, from: 1, duration: 1.5))
            #expect(read.left.count <= 48_000, "\(read.left.count - 48_000) samples past the end")
            #expect(read.left.count > 47_000)
        }
        #expect(await Self.read(composed, curves: curves, from: 2, duration: 0.5) == nil)
    }
}
