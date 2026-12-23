import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Nesting past what a build can take is refused before it is built
/// (code-review-notes.md, F125).
struct NestingLimitTests {
    private let second = CMTime(value: 1, timescale: 1)

    /// Main and `count` others, each with a shape and, `uses` times at
    /// once, the one after it.
    private func nested(_ count: Int, uses: Int) throws -> EditingProject {
        var project = EditingProject.empty
        project.timelines[0].frameSize = CGSize(width: 64, height: 36)
        let added = project.addShapeLayer(.ellipse, to: project.rootTimelineID, duration: second)
        try #require(added != nil)
        let main = project.timelines[0]
        project.timelines = (0...count).map { index in
            var timeline = main
            if index > 0 { timeline.id = UUID() }
            return timeline
        }
        for index in 0..<count {
            embed(project.timelines[index + 1].id, in: index, of: &project, times: uses)
        }
        return project
    }

    private func embed(_ id: UUID, in index: Int, of project: inout EditingProject, times: Int = 1) {
        for _ in 0..<times {
            let clip = TimelineClip(source: .timeline(id), startOffset: .zero, trimStart: .zero, trimEnd: second)
            project.timelines[index].layers.append(TimelineLayer(customName: nil, kind: .video, clips: [clip]))
        }
    }

    private func build(_ project: EditingProject) async throws -> ComposedTimeline {
        try await CompositionExporter.buildComposedTimeline(for: project, timelineID: project.rootTimelineID)
    }

    @Test func theDeepestNestingDraws() async throws {
        let composed = try await build(nested(NestingLimit.deepest, uses: 1))
        let generator = AVAssetImageGenerator(asset: composed.composition)
        generator.videoComposition = composed.videoComposition
        let image = try await generator.image(at: CMTime(value: 1, timescale: 2)).image
        #expect(image.width == 64)
    }

    @Test(arguments: [NestingLimit.deepest + 1, ProjectStore.deepestNesting])
    func deeperIsRefused(_ depth: Int) async throws {
        let project = try nested(depth, uses: 1)
        do {
            _ = try await build(project)
            Issue.record("Timelines nested \(depth) deep were built")
        } catch CompositionError.nestedTooDeep {}
    }

    /// Adjustment layers hold those below them, so they add up as nesting
    /// does, and with it.
    @Test func adjustmentLayersStackedPastDrawingAreRefused() async throws {
        func adjusted(_ layers: Int, inEachOf timelines: Int) throws -> EditingProject {
            var project = try nested(timelines - 1, uses: 1)
            for id in project.timelines.map(\.id) {
                for _ in 0..<layers {
                    let added = project.addAdjustmentLayer(to: id, duration: second)
                    try #require(added != nil)
                }
            }
            return project
        }
        _ = try await build(adjusted(12, inEachOf: 1))
        for (layers, timelines) in [(NestingLimit.deepestDrawing + 1, 1), (12, 3)] {
            do {
                _ = try await build(adjusted(layers, inEachOf: timelines))
                Issue.record("\(layers) adjustment layers in each of \(timelines) timelines were built")
            } catch CompositionError.stackedTooDeep {}
        }
    }

    /// Each reaching a layer further than the one above, they draw what is
    /// below them three times each.
    @Test func adjustmentLayersDrawingOverAndOverAreRefused() async throws {
        func staggered(_ count: Int) throws -> EditingProject {
            var project = try nested(0, uses: 0)
            let shape = project.timelines[0].layers[0]
            project.timelines[0].layers = (0...count).map { _ in
                var layer = shape
                layer.id = UUID()
                layer.clips[0].id = UUID()
                return layer
            }
            let shapes = project.timelines[0].layers.map(\.id)
            for index in (0..<count).reversed() {
                let added = project.addAdjustmentLayer(to: project.rootTimelineID, duration: second)
                try #require(added != nil)
                project.timelines[0].layers[0].clips[0].reach = shapes[index]
            }
            return project
        }
        _ = try await build(staggered(4))
        do {
            _ = try await build(staggered(20))
            Issue.record("20 adjustment layers each reaching further were built")
        } catch CompositionError.stackedTooDeep {}
    }

    /// Adjustments that all stop at one layer draw it once each, not twice
    /// as often for every one (F125).
    @Test func stackedAdjustmentsDrawWhatTheyReachOnceEach() throws {
        var harness = CompositorHarness()
        try harness.addSolid(track: 1, SIMD4(0.9, 0.1, 0.1, 1))
        try harness.addSolid(track: 2, SIMD4(0.1, 0.2, 0.9, 1))
        var gain = Effect(kind: .color, controls: [EffectControl(kind: .saturation)])
        gain.controls[0].number = AnimatedValue(ComponentValue(values: [0]))
        let reached = UUID()
        var layers: Set<UUID> = [reached]
        var adjustments: [DrawClip] = []
        for _ in 0..<10 {
            let adjustment = CompositorHarness.adjustment(effects: [gain], reaching: layers)
            layers.insert(adjustment.layerID)
            adjustments.insert(adjustment, at: 0)
        }
        let clips = adjustments + [CompositorHarness.clip(track: 1, layer: reached), CompositorHarness.clip(track: 2)]
        let instruction = LayeredInstruction(
            timeRange: CMTimeRange(start: .zero, duration: second), clips: try DrawClip.assembled(clips),
            renderSize: harness.size, colorSpace: .rec709
        )
        let pictures = harness.pictures
        let drawn = Counter()
        _ = LayeredCompositor.compose(instruction, at: .zero, outputSize: harness.size) { track in
            if track == 1 { drawn.count += 1 }
            return pictures[track]
        }
        #expect(drawn.count == 11)
        let frame = try harness.draw(clips)
        let pixel = harness.pixel(frame, x: 4, y: 4)
        #expect(abs(pixel.x - pixel.z) < 0.02, "\(pixel)")
    }

    private final class Counter: @unchecked Sendable {
        var count = 0
    }

    /// Each timeline using the next three times makes 3^10 clips of 11.
    @Test func timelinesUsedOverAndOverAreRefused() async throws {
        let project = try nested(10, uses: 3)
        do {
            _ = try await build(project)
            Issue.record("59,049 clips were built")
        } catch CompositionError.tooManyNestedClips {}
    }

    /// A second's loop of 13 clips under a 24-minute episode is 20,160 in
    /// all, but only its first round counts as other nesting does.
    @Test func aShortLoopUnderAnEpisodeIsBuilt() async throws {
        let composed = try await build(try LoadLimitsProbe.loops(1_440))
        #expect(composed.composition.duration.seconds == 1_440)
    }

    @Test func laterRoundsHaveALimitOfTheirOwn() throws {
        let limit = NestingLimit()
        limit.isRepeating = true
        for _ in 0..<NestingLimit.mostRepeatedClips { try limit.countClip() }
        do {
            try limit.countClip()
            Issue.record("One too many was counted")
        } catch CompositionError.tooManyRepeatedClips {}
        limit.isRepeating = false
        for _ in 0..<NestingLimit.mostClips { try limit.countClip() }
        do {
            try limit.countClip()
            Issue.record("One too many was counted")
        } catch CompositionError.tooManyNestedClips {}
    }

    @Test func aWaveformHearsOnlySoMany() throws {
        var project = try nested(7, uses: 5)
        let song = MediaClip(
            name: "Song", kind: .audio, url: URL(fileURLWithPath: "/nowhere/song.wav"), duration: second,
            frameRate: 0, colorSpace: .rec709, codecName: "Test", hasAudio: true
        )
        project.addMedia(song)
        let heard = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: second)
        project.timelines[7].layers.append(TimelineLayer(customName: nil, kind: .sound, clips: [heard]))
        let shape = try #require(project.timelines[0].layers.flatMap(\.clips).first { $0.source == .graphic })
        let added = project.addEffect(.waveform, toClip: shape.id, in: project.rootTimelineID)
        try #require(added != nil)
        let main = project.timelines[0]
        let clip = try #require(main.layers.flatMap(\.clips).first(id: shape.id))
        let sounds = project.waveformSounds(for: clip, in: main)
        let sources = try #require(sounds.values.first?.sources)
        #expect(!sources.isEmpty)
        #expect(sources.count <= NestingLimit.mostClips)
    }

    @Test func nestingIsMeasured() throws {
        #expect(try nested(0, uses: 0).deepestNesting() == 0)
        var project = try nested(5, uses: 2)
        #expect(project.deepestNesting() == 5)
        #expect(project.deepestNesting(in: project.timelines[2].id) == 3)
        // A shorter way to the last doesn't count for less.
        embed(project.timelines[5].id, in: 0, of: &project)
        #expect(project.deepestNesting() == 5)
        embed(project.timelines[2].id, in: 5, of: &project)
        #expect(project.deepestNesting() == nil)
    }

    @Test func aProjectNestedPastLookingThroughIsRefused() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "amv-nesting-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let opens = root.appending(path: "Opens.amv", directoryHint: .isDirectory)
        _ = try await ProjectStore.save(nested(ProjectStore.deepestNesting, uses: 1), to: opens)
        let opened = try await ProjectStore.load(from: opens).project
        #expect(opened.timelines.count == ProjectStore.deepestNesting + 1)

        let refused = root.appending(path: "Refused.amv", directoryHint: .isDirectory)
        _ = try await ProjectStore.save(nested(5_000, uses: 1), to: refused)
        do {
            _ = try await ProjectStore.load(from: refused)
            Issue.record("Timelines nested 5,000 deep opened")
        } catch ProjectStoreError.invalidFile(let detail) {
            #expect(detail.contains("nested 5000 deep"), "\(detail)")
        }
    }
}
