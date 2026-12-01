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
    ]

    @Test(arguments: ranges)
    func aReadEndingInsideSpedUpSoundReturnsWhatItAskedFor(_ range: Range) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-mixreading-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sound = ExportReachTests.Sound(tone: range.length * range.speed / 100, speed: range.speed, changesPitch: range.changesPitch, file: range.file)
        let project = try await ExportReachTests.project(ExportReachTests.Case(name: range.testDescription, sounds: [sound], heard: []), in: directory)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        let rate = 48_000.0

        let read = try #require(MixReading.read(composed, curves: curves, from: range.from, duration: range.to - range.from, sampleRate: rate))
        #expect(abs(read.start - range.from) < 1 / rate, "starts at \(read.start)")
        #expect(abs(Double(read.left.count) - (range.to - range.from) * rate) <= 1, "\(read.left.count) samples")

        // The sound a read running on past the sped-up sound gives, which
        // ends: the same to where the stage looks ahead past the read's
        // end, which is what differs. Changing pitch, it is the same to
        // within its last 10 ms; `.spectral` looks ahead further (its first
        // difference measured 35 to 40 ms from the end), and there is the
        // same loudness in another phase.
        let end = composed.composition.duration.seconds
        let whole = try #require(MixReading.read(composed, curves: curves, from: range.from, duration: end - range.from, sampleRate: rate))
        let count = min(read.left.count, whole.left.count)
        let tail = Int((range.changesPitch ? 0.01 : 0.05) * rate)
        var worst = 0.0
        for index in 0..<max(0, count - tail) {
            worst = max(worst, Double(max(abs(read.left[index] - whole.left[index]), abs(read.right[index] - whole.right[index]))))
        }
        #expect(worst <= 1e-4, "differs from a read running on by \(worst) before its last \(tail) samples")
        func level(_ samples: [Float]) -> Double {
            let last = samples.prefix(count).suffix(Int(0.1 * rate))
            return 20 * log10(max(1e-9, sqrt(last.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, last.count)))))
        }
        #expect(abs(level(read.left) - level(whole.left)) <= 1, "its last 100 ms at \(level(read.left)) dB against \(level(whole.left)) dB")
    }
}
