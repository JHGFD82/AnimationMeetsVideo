import AVFoundation
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Scrub reads of retimed sound, which is rendered for them
/// (`RetimedScrubSound`) instead of read through AVFoundation's time-pitch
/// stage, whose reads stalled for good (F145, F166). Each clip is the
/// tone `ExportReachTests` writes, 440 Hz, played for 2 s from the
/// timeline's start; what it should sound like is known without reading
/// it through the stage.
@Suite struct RetimedScrubSoundTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var speed: Double
        var changesPitch: Bool
        var file = ExportReachTests.FileFormat.float
        var testDescription: String { "\(Int(speed))% \(changesPitch ? "changing" : "keeping") pitch, \(file)" }
    }

    static let cases: [Case] = [
        Case(speed: 200, changesPitch: true),
        Case(speed: 400, changesPitch: true),
        Case(speed: 1200, changesPitch: true),
        Case(speed: 50, changesPitch: true),
        Case(speed: 300, changesPitch: false),
        Case(speed: 400, changesPitch: false),
        Case(speed: 50, changesPitch: false),
        Case(speed: 200, changesPitch: true, file: .aac),
        Case(speed: 200, changesPitch: false, file: .int16Mono44k),
        Case(speed: 200, changesPitch: true, file: .opusMatroska),
    ]

    static let rate = 48_000.0
    /// How long the clip plays in the timeline.
    static let length = 2.0

    private static func composed(speed: Double, changesPitch: Bool, file: ExportReachTests.FileFormat, in directory: URL) async throws -> (ComposedTimeline, MixCurves) {
        let sound = ExportReachTests.Sound(tone: length * speed / 100, speed: speed, changesPitch: changesPitch, file: file)
        let project = try await ExportReachTests.project(ExportReachTests.Case(name: "\(speed)", sounds: [sound], heard: []), in: directory)
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        return (composed, MixCurves(MixCurves.of(project)))
    }

    private static func rms(_ samples: [Float], from: Double, to: Double) -> Double {
        let slice = samples[max(0, Int(from * rate))..<min(samples.count, Int(to * rate))]
        return sqrt(slice.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, slice.count)))
    }

    /// Positive-going zero crossings a second.
    private static func frequency(_ samples: [Float], from: Double, to: Double) -> Double {
        let slice = Array(samples[Int(from * rate)..<Int(to * rate)])
        let crossings = zip(slice, slice.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        return Double(crossings) / (to - from)
    }

    /// The sound is rendered rather than read through the stage, at the
    /// clip's speed: changing pitch, the tone is that many times higher;
    /// keeping it, still 440 Hz. It is as loud as the tone played at its
    /// own speed, from the clip's start to its end and not after, so the
    /// rendering is placed where the clip is heard.
    @Test(arguments: cases)
    func retimedSoundIsRenderedAtItsSpeedAndPitch(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-scrubsound-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (composed, curves) = try await Self.composed(speed: test.speed, changesPitch: test.changesPitch, file: test.file, in: directory)
        // In a directory of its own: its tone file has the same name.
        let plainDirectory = directory.appending(path: "plain")
        try FileManager.default.createDirectory(at: plainDirectory, withIntermediateDirectories: true)
        let (plain, plainCurves) = try await Self.composed(speed: 100, changesPitch: false, file: test.file, in: plainDirectory)
        // Into the silence after the clip, short of the track's end.
        let read = 2.2

        // It reads the source, which a few of these at once on the pool of a
        // small Mac stalled for good (F160).
        let rendered = try await OffPool.run { RetimedScrubSound.rendered(composed, from: 0, to: read, in: directory) }
        #expect(rendered != nil, "rendered, not read through the stage")
        rendered?.discard()
        let (sound, reference) = try await OffPool.run {
            (MixReading.read(composed, curves: curves, from: 0, duration: read, sampleRate: Self.rate),
             MixReading.read(plain, curves: plainCurves, from: 0, duration: read, sampleRate: Self.rate))
        }
        let left = try #require(sound).left
        let expected = try #require(reference).left
        // As many samples as the clip at its own speed, whose sound ends
        // at 2 s, and the silence read after it: read from the start, a
        // 44.1 kHz source's mix begins 17 samples short either way.
        #expect(abs(Double(left.count - expected.count) - (read - Self.length) * Self.rate) <= 1, "\(left.count) samples, \(expected.count) at its own speed")

        let pitch = 440 * (test.changesPitch ? test.speed / 100 : 1)
        let heard = Self.frequency(left, from: 0.2, to: 1.8)
        #expect(abs(heard / pitch - 1) < 0.02, "\(heard) Hz, not \(pitch)")

        let level = Self.rms(expected, from: 0.2, to: 1.8)
        let loudness = 20 * log10(Self.rms(left, from: 0.2, to: 1.8) / level)
        #expect(abs(loudness) < 1.5, "\(loudness) dB from the tone at its own speed")

        // Heard throughout the clip, in 10 ms windows, and silent after.
        let quiet = stride(from: 0.02, to: Self.length - 0.03, by: 0.01).filter { Self.rms(left, from: $0, to: $0 + 0.01) < level / 2 }
        #expect(quiet.isEmpty, "quiet inside the clip from \(quiet.first ?? 0) s, \(quiet.count) windows")
        let after = Self.rms(left, from: Self.length + 0.03, to: read)
        #expect(after < level / 100, "\(after) after the clip")
    }
}
