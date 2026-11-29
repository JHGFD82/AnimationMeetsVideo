import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A backwards clip's footage is a piece for every frame, each stretched
/// over its frame; the pieces must meet, with no empty edit between them.
/// Read from a moment in nanoseconds, as at −37.5%, a stretched piece came
/// out cut to the microsecond and left 667 ns empty before the next, and
/// a reader passing those pieces through stalled for good now and then
/// (code-review-notes.md, F138). The cases are `FrameIdentityTests`',
/// one at a time, as its fixtures are written once for each source.
@Suite(.serialized) struct BackwardsPieceTests {
    @Test(arguments: ["24 on 24.000 at -37.5%", "29.97 on 24.000 at -37.5%", "24 on 24.000 at -100.0%"])
    func aBackwardsClipsPiecesMeetWithNothingEmptyBetween(_ name: String) async throws {
        let testCase = try #require(FrameIdentityTests.cases.first { $0.testDescription == name })
        let source = try #require(FrameIdentityTests.sources[testCase.source])
        let movie = try await FrameIdentityTests.Fixtures.shared.movie(testCase.source, source)
        let file = try await FrameIdentityTests.FileFacts.read(movie)
        let project = try FrameIdentityTests.project(for: testCase, movie: movie, file: file)

        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let track = try #require(composed.composition.tracks(withMediaType: .video).first)
        let segments: [AVCompositionTrackSegment] = track.segments
        let empty = segments.filter(\.isEmpty)
        #expect(segments.count > 40)
        #expect(empty.isEmpty, "\(empty.count) of \(segments.count) segments empty, the first at \(empty.first?.timeMapping.target.start.seconds ?? 0) s")
        // Each piece but the last is exactly a frame, and the last at least
        // a frame less a microsecond: no piece of its own for what a
        // clip's end rounded to the nanosecond leaves past its last frame,
        // which kept 1/48000 s and made an extra frame.
        let frame = testCase.timeline
        func exact(_ time: CMTime) -> String { "\(time.value)/\(time.timescale)" }
        let short = segments.dropLast().filter { $0.timeMapping.target.duration != frame }
        #expect(short.isEmpty, "\(short.count) pieces aren't a frame long, as \(short.first.map { exact($0.timeMapping.target.duration) } ?? "")")
        let last = try #require(segments.last).timeMapping.target
        #expect(last.duration.seconds > frame.seconds - 1e-6, "the last piece, at \(exact(last.start)), is \(exact(last.duration))")
        #expect(segments.count == Int((composed.composition.duration.seconds / frame.seconds).rounded()), "\(segments.count) pieces")
    }
}
