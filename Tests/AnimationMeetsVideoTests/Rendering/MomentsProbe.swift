import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Effects that read other moments, drawn each way a frame can be (phase 7,
/// "Effects that read other moments", code-review-plan.md): frames drawn in
/// playback order from the start, against the same frame drawn alone after
/// a seek, in a ProRes 4444 export, and in a ProRes 422 export reusing a
/// background render of every stretch. The outlines movie
/// (`ReviewFixtures`), which moves every frame, from a second in, with
/// Feedback, Slit-Scan or Flow Smear at their defaults, Trails (4, two
/// frames apart) or nothing; a Morph across a cut; and half speed with
/// optical-flow frame blending. For each it prints whether the effect
/// changed the frame at all (against the same frame without it), the
/// differences in 8-bit levels, and the export's length against the
/// timeline's.
///
///     MOMENTS_PROBE=1 swift test --filter MomentsProbe
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MOMENTS_PROBE"] != nil))
struct MomentsProbe {
    static let frames = 72

    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var kind: String
        /// The timeline frames looked at.
        var at: [Int]
        var testDescription: String { name }
    }

    static let cases: [Case] = [
        Case(name: "no effect", kind: "none", at: [0, 6]),
        Case(name: "Feedback", kind: "feedback", at: [0, 6]),
        Case(name: "Slit-Scan", kind: "slitScan", at: [0, 6]),
        Case(name: "Flow Smear", kind: "flowSmear", at: [0, 6]),
        Case(name: "Trails", kind: "trails", at: [0, 6]),
        Case(name: "a Morph across a cut", kind: "morph", at: [12]),
        Case(name: "half speed, optical-flow blending", kind: "opticalFlow", at: [5]),
    ]

    /// The outlines movie, `frames` long at 24 fps, written into `root` as
    /// ProRes 422, or `codec`.
    static func movie(in root: URL, codec: AVVideoCodecType = .proRes422) async throws -> URL {
        let movie = root.appending(path: "outlines.mov")
        try await ReviewFixtures.writeMovie(to: movie, picture: .outlines, timing: .constant(CMTime(value: 1, timescale: 24)), count: frames, codec: codec)
        return movie
    }

    /// `kind`'s project: an effect kind's raw value, "trails", "none",
    /// "morph" or "opticalFlow" (see the suite's description).
    @MainActor
    static func project(_ kind: String, movie: URL) throws -> EditingProject {
        let media = MediaClip(name: "outlines", kind: .video, url: movie, duration: CMTime(value: CMTimeValue(frames), timescale: 24),
                              frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422")
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.timelines[0].frameSize = CGSize(width: ReviewFixtures.width, height: ReviewFixtures.height)
        let imported = project.importClip(media, intoTimeline: t)
        let placed = try #require(imported)
        switch kind {
        case "morph":
            project.trimClipEnd(placed.clipID, in: t, layer: placed.layerID, to: CMTime(value: 12, timescale: 24))
            let b = TimelineClip(source: .media(media.id), startOffset: CMTime(value: 12, timescale: 24),
                                 trimStart: CMTime(value: 36, timescale: 24), trimEnd: CMTime(value: 60, timescale: 24))
            let index = try #require(project.timelines.firstIndex { $0.id == t })
            project.timelines[index].layers[0].clips.append(b)
            project.setTransition(.morph, at: .leading, of: b.id, in: t, layer: placed.layerID)
            project.applyJointEdit(.place(duration: CMTime(value: 8, timescale: 24), lead: CMTime(value: 4, timescale: 24)), at: b.id, in: t, layer: placed.layerID)
        case "opticalFlow":
            project.editClip(placed.clipID, in: t) { clip in
                clip.time.speed = AnimatedValue(50)
                clip.time.frameBlending = .opticalFlow
            }
        default:
            // A second into the movie, so it has frames before the clip.
            project.editClip(placed.clipID, in: t) { clip in
                clip.trimStart = CMTime(value: 1, timescale: 1)
                if kind == "trails" { clip.shutter.trails = Trails(count: 4, delay: CMTime(value: 2, timescale: 24)) }
            }
            if kind != "none", kind != "trails" {
                let effect = try #require(EffectKind(rawValue: kind))
                #expect(project.addEffect(effect, toClip: placed.clipID, in: t) != nil)
            }
        }
        return project
    }

    /// 8-bit RGB of each frame `composed`'s compositor draws from frame
    /// `start` for `count` frames, read in order.
    static func drawn(_ composed: ComposedTimeline, from start: Int, count: Int) async throws -> [[UInt8]] {
        let reader = try AVAssetReader(asset: composed.composition)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: composed.composition.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf]
        )
        output.videoComposition = composed.videoComposition
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(start), timescale: 24), duration: CMTime(value: CMTimeValue(count), timescale: 24))
        #expect(reader.startReading())
        var out: [[UInt8]] = []
        try await OffPool.run {
            while let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) {
                out.append(try ViewerAgainstExportProbe.rgb(buffer))
            }
        }
        return out
    }

    /// The largest and mean difference in levels, and the mean of `a`
    /// less `b` in each of red, green and blue.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> (largest: Int, mean: Double, signed: [Double]) {
        var largest = 0, sum = 0.0, signed = [0.0, 0.0, 0.0]
        for (index, (p, q)) in zip(a, b).enumerated() {
            let d = Int(p) - Int(q)
            largest = max(largest, abs(d)); sum += Double(abs(d)); signed[index % 3] += Double(d)
        }
        let pixels = Double(max(a.count / 3, 1))
        return (largest, sum / Double(max(a.count, 1)), signed.map { $0 / pixels })
    }

    private static func describe(_ a: [UInt8]?, _ b: [UInt8]?) -> String {
        guard let a, let b, a.count == b.count else { return "no frame" }
        let found = difference(a, b)
        return String(format: "largest %d, mean %.2f (r %+.2f g %+.2f b %+.2f)", found.largest, found.mean, found.signed[0], found.signed[1], found.signed[2])
    }

    @Test(arguments: cases)
    @MainActor func aFrameDrawnEachWay(_ test: Case) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-moments-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = try await Self.movie(in: root)
        let project = try Self.project(test.kind, movie: movie)
        let t = project.rootTimelineID
        let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: t)
        let count = (test.at.max() ?? 0) + 1
        let inOrder = try await Self.drawn(composed, from: 0, count: count)
        // The same clip without the effect, for whether it changed anything.
        var plain: [[UInt8]]?
        if ["feedback", "slitScan", "flowSmear", "trails"].contains(test.kind) {
            let without = try Self.project("none", movie: movie)
            plain = try await Self.drawn(try await CompositionExporter.buildComposedTimeline(for: without, timelineID: without.rootTimelineID), from: 0, count: count)
        }

        let exported = root.appending(path: "4444.mov")
        _ = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes4444, to: exported)
        let exportedFrames = try await ViewerAgainstExportProbe.decoded(exported)

        let package = root.appending(path: "Probe.amv", directoryHint: .isDirectory)
        try ProjectStore.preparePackage(at: package)
        let cache = RenderCache(packageURL: package)
        for segment in composed.segments where segment.needsRender {
            try await SegmentRenderer.render(segment, from: composed, into: cache)
        }
        let fromRenders = root.appending(path: "422-renders.mov")
        let reused = try await CompositionExporter.export(project: project, timelineID: t, preset: .proRes422, to: fromRenders, cache: cache)
        let renderedFrames = try await ViewerAgainstExportProbe.decoded(fromRenders)

        func frames(_ seconds: Double) -> Int { Int((seconds * 24).rounded()) }
        let length = try await AVURLAsset(url: exported).load(.duration)
        print("MomentsProbe: \(test.name): \(composed.segments.count) stretches; exported \(frames(length.seconds)) frames long, "
              + "the timeline \(frames(project.timeline(id: t)?.duration.seconds ?? 0))")
        for frame in test.at {
            let reference = frame < inOrder.count ? inOrder[frame] : nil
            let seek = try await Self.drawn(composed, from: frame, count: 1).first
            var line = "MomentsProbe: \(test.name), frame \(frame):"
            if let plain {
                line += " against no effect \(Self.describe(reference, frame < plain.count ? plain[frame] : nil));"
            }
            line += " after a seek \(Self.describe(seek, reference));"
            line += " exported \(Self.describe(frame < exportedFrames.count ? exportedFrames[frame] : nil, reference));"
            line += " from \(reused) render(s) \(Self.describe(frame < renderedFrames.count ? renderedFrames[frame] : nil, reference))"
            print(line)
        }
    }
}
