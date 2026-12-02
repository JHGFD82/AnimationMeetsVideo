import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Playback mixes through audio taps and exports without them
/// (`TapFreeMix`, F131 in code-review-notes.md): the same mixing code, its
/// sound reached two ways. These hold the two to the same samples on a few
/// projects quick to read, in every run, so what is heard and what is
/// exported can't drift apart unnoticed; `TapFreeMixProbe` (gated)
/// compares them on many more. Voice isolation is left out: its sound
/// differs by about 1e-5 from one read to the next, either way.
struct PlaybackExportMixTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        /// Frames that may differ by more than 1e-4: none, but where sound
        /// retimed keeping its pitch is cut at its end, measured at 1 to 10.
        var differing = 0
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        Case(name: "volume and pan keyframed"),
        Case(name: "mono, panned"),
        Case(name: "an equal-power crossfade at a cut"),
        Case(name: "a layer's EQ, compressor and volume"),
        Case(name: "reach: at twice its speed, changing pitch"),
        Case(name: "reach: at half its speed", differing: 16),
    ]

    @Test(arguments: cases)
    func playbackAndExportMixTheSame(_ test: Case) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "amv-mixes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let built: TapFreeMixProbe.Built
        if let make = TapFreeMixProbe.built.first(where: { $0.0 == test.name })?.1 {
            built = try make()
        } else {
            let reach = try #require(ExportReachTests.cases.first { "reach: \($0.name)" == test.name })
            built = TapFreeMixProbe.Built(project: try await ExportReachTests.project(reach, in: directory))
        }
        defer { for file in built.files { try? FileManager.default.removeItem(at: file) } }
        let project = built.project
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
        let curves = MixCurves(MixCurves.of(project))
        let frames = Int((composed.composition.duration.seconds * TapFreeMixProbe.sampleRate).rounded())
        let played = try await TapFreeMixProbe.tapped(composed, curves: curves)
        let (exported, _) = try await TapFreeMixProbe.tapFree(composed, curves: curves)
        #expect(played.left.contains { abs($0) > 0.01 }, "the playback mix was silent")
        #expect(exported.left.contains { abs($0) > 0.01 }, "the export mix was silent")
        let comparison = TapFreeMixProbe.compare(played, exported, frames: frames)
        #expect(
            comparison.differingFrames <= test.differing && comparison.levelAwayFromEdges < -100,
            "\(comparison.differingFrames) frames differ, the largest by \(comparison.largest) at \(comparison.largestAt) s; \(comparison.levelAwayFromEdges) dB away from edges"
        )
    }
}
