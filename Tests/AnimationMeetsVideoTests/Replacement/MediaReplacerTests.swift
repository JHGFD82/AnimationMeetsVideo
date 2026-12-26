import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct MediaReplacerTests {
    private let pattern: [(amplitude: Float, seconds: Double)] = [
        (0.1, 1.0), (0.8, 2.0), (0.02, 0.5), (0.4, 1.5), (0.9, 1.0), (0.2, 2.5),
        (0.6, 0.7), (0.05, 1.3), (0.7, 1.8), (0.3, 1.2),
    ]

    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
    }

    private struct Fixture {
        let directory: URL
        let original: URL
        var asset: MediaClip
        var reference: AssetReference
    }

    private func makeFixture() async throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-replacer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = directory.appending(path: "original.wav")
        try writeTone(to: original, segments: pattern)
        let asset = try await MediaImporter.importClip(at: original, packageURL: nil)
        let reference = try await ReferenceCapture.capture(url: original)
        return Fixture(directory: directory, original: original, asset: asset, reference: reference)
    }

    @Test func aLateStartIsFoundFromTheAudio() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let replacement = fixture.directory.appending(path: "replacement.wav")
        try writeTone(to: replacement, segments: [(0, 1.5)] + pattern)

        let analysis = try await MediaReplacer.analyze(
            candidate: replacement, replacing: fixture.asset, reference: fixture.reference,
            originalScores: .failure(.notCaptured), usedRanges: [range(2, 8)], packageURL: nil
        )

        #expect(analysis.hasReference)
        #expect(analysis.suggestion?.method == .audio)
        #expect(abs(analysis.proposedOffset.seconds - 1.5) < 0.02)
        #expect(!analysis.needsNoQuestions)
        guard case .needsConfirmation(let suggestion) = analysis.verdict else {
            Issue.record("a shifted file should ask for confirmation")
            return
        }
        #expect(suggestion?.isConfident == true)
        #expect(analysis.missingRanges.isEmpty)
    }

    @Test func theSameRecordingNeedsNoQuestions() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let replacement = fixture.directory.appending(path: "replacement.wav")
        try writeTone(to: replacement, segments: pattern)

        let analysis = try await MediaReplacer.analyze(
            candidate: replacement, replacing: fixture.asset, reference: fixture.reference,
            originalScores: .failure(.notCaptured), usedRanges: [range(2, 8)], packageURL: nil
        )

        #expect(analysis.verdict == .aligned)
        #expect(analysis.proposedOffset == .zero)
        #expect(analysis.needsNoQuestions)
    }

    @Test func aMissingReferenceCannotBeCompared() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let replacement = fixture.directory.appending(path: "replacement.wav")
        try writeTone(to: replacement, segments: pattern)

        let analysis = try await MediaReplacer.analyze(
            candidate: replacement, replacing: fixture.asset, reference: nil,
            originalScores: .failure(.notCaptured), usedRanges: [range(2, 8)], packageURL: nil
        )

        #expect(!analysis.hasReference)
        #expect(analysis.suggestion == nil)
        #expect(!analysis.needsNoQuestions)
    }

    @Test func aTooShortFileLeavesRangesMissing() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let replacement = fixture.directory.appending(path: "short.wav")
        try writeTone(to: replacement, segments: Array(pattern.prefix(5)))   // 6 s

        let analysis = try await MediaReplacer.analyze(
            candidate: replacement, replacing: fixture.asset, reference: fixture.reference,
            originalScores: .failure(.notCaptured), usedRanges: [range(2, 10)], packageURL: nil
        )

        #expect(!analysis.missingRanges.isEmpty)
        #expect(analysis.report.blockers.contains { if case .missingRanges = $0 { true } else { false } })
        #expect(!analysis.missingRanges(forOffset: .zero).isEmpty)
        #expect(analysis.missingRanges(forOffset: .zero) == analysis.missingRanges)
    }

    @Test func aReplacementWithoutAudioIsABlocker() async throws {
        let fixture = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let silentVideo = fixture.directory.appending(path: "silent.mov")
        try await writeCompressedMovie(to: silentVideo, segments: [(100, 240)])

        let analysis = try await MediaReplacer.analyze(
            candidate: silentVideo, replacing: fixture.asset, reference: fixture.reference,
            originalScores: .failure(.notCaptured), usedRanges: [], packageURL: nil
        )

        #expect(analysis.report.blockers.contains(.lostAudio))
    }

    @Test func silentVideoIsAlignedByItsCuts() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-replacer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "original.mov")
        let replacement = directory.appending(path: "replacement.mov")
        try await writeCompressedMovie(to: original, segments: [(0, 24), (255, 36), (60, 24), (200, 48), (20, 24)])
        try await writeCompressedMovie(to: replacement, segments: [(0, 36), (255, 36), (60, 24), (200, 48), (20, 24)])

        let asset = try await MediaImporter.importClip(at: original, packageURL: nil)
        let reference = try await ReferenceCapture.capture(url: original)
        let scores = try await FrameScorer.score(url: original)

        let analysis = try await MediaReplacer.analyze(
            candidate: replacement, replacing: asset, reference: reference,
            originalScores: .success(scores), usedRanges: [range(0, 5)], packageURL: nil
        )

        #expect(analysis.suggestion?.method == .cuts)
        #expect(abs(analysis.proposedOffset.seconds - 0.5) < 0.05)
    }

    // F77: sound finds an offset to 10 ms, so a file exactly one frame late
    // at 24 fps (41.7 ms) comes back 40 ms late. Left there, every original
    // frame time lands just before the frame it means and shows the one
    // before; and within the old one-frame tolerance it was even taken for
    // in sync with no offset, and replaced without asking.
    private func heard(_ seconds: Double) -> AlignmentSuggestion {
        AlignmentSuggestion(offset: CMTime(seconds: seconds, preferredTimescale: 100), method: .audio, confidence: 0.8)
    }

    @Test func aFileOneFrameLateByItsSoundIsProposedOneWholeFrameLate() {
        let settled = MediaReplacer.settle(heard(0.04), currentOffset: .zero, frameRate: 24)
        #expect(settled.verdict == .needsConfirmation(suggestion: MediaReplacer.onFrames(heard(0.04), frameRate: 24)))
        #expect(settled.proposedOffset == CMTime(value: 1, timescale: 24))
    }

    @Test func anOffsetFromSoundLandsOnNTSCFramesExactly() {
        let late = MediaReplacer.settle(heard(0.04), currentOffset: .zero, frameRate: 24_000.0 / 1001)
        #expect(late.proposedOffset == CMTime(value: 1001, timescale: 24_000))
        let early = MediaReplacer.settle(heard(-2.0), currentOffset: .zero, frameRate: 30_000.0 / 1001)
        #expect(CMTimeCompare(early.proposedOffset, CMTime(value: -60 * 1001, timescale: 30_000)) == 0)
    }

    @Test func aSuggestionWithinHalfAFrameKeepsTheOffsetInEffect() {
        let current = CMTime(value: 3, timescale: 24)
        let settled = MediaReplacer.settle(heard(0.13), currentOffset: current, frameRate: 24)
        #expect(settled.verdict == .aligned)
        #expect(settled.proposedOffset == current)
    }

    @Test func soundAloneIsLeftAsFoundAndAsksForMoreThanAnEnvelopeStep() {
        let settled = MediaReplacer.settle(heard(0.04), currentOffset: .zero, frameRate: 0)
        #expect(settled.proposedOffset == CMTime(value: 4, timescale: 100))
        #expect(settled.verdict != .aligned)
        #expect(MediaReplacer.settle(heard(0.01), currentOffset: .zero, frameRate: 0).verdict == .aligned)
    }
}
