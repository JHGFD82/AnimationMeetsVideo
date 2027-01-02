import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Pieces played from the renders that have some of their frames
/// (`RenderFrames`), only the rest being rendered.
@Suite struct RenderFramesTests {
    /// Two movies whose every frame is a gray unlike the ones beside it, one
    /// at half opacity over the other, at a frame rate.
    private struct Stack {
        let root: URL
        let cache: RenderCache
        let rate: Double
        let frame: CMTime
        var project = EditingProject.empty
        var timelineID: UUID { project.rootTimelineID }
        var bottom = UUID(), top = UUID()
        let over: MediaClip

        static let frames = 72

        init(rate: Double = 24) async throws {
            self.rate = rate
            frame = Timeline.frameDuration(for: rate)
            root = FileManager.default.temporaryDirectory.appending(path: "amv-frames-\(UUID().uuidString)", directoryHint: .isDirectory)
            let package = root.appending(path: "Test.amv", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try ProjectStore.preparePackage(at: package)
            cache = RenderCache(packageURL: package)
            // At a whole rate, and a little longer than what is played.
            let fps = Int32(rate.rounded()), footage = Self.frames + 8
            var media: [MediaClip] = []
            for (name, step) in [("under", 37), ("top", 53), ("over", 71)] {
                let url = root.appending(path: "\(name).mov")
                try await writeMovie(to: url, segments: (0..<footage).map { (luma: UInt8(30 + $0 * step % 190), frames: 1) }, fps: fps)
                media.append(MediaClip(
                    name: name, kind: .video, url: url, duration: CMTime(value: CMTimeValue(footage), timescale: fps),
                    frameRate: Double(fps), colorSpace: .rec709, codecName: "ProRes 422"
                ))
            }
            over = media[2]
            project.timelines[0].frameSize = CGSize(width: 128, height: 72)
            project.timelines[0].frameRate = rate
            bottom = try place(media[0], frames: 0..<Self.frames)
            top = try place(media[1], frames: 0..<Self.frames)
            project.setOpacity(50, ofClip: top, in: timelineID)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }

        func time(_ index: Int) -> CMTime { CMTimeMultiply(frame, multiplier: Int32(index)) }

        /// Lays a clip on a layer of its own, over the rest, playing its
        /// frames in `frames` where they'd be had it started at zero.
        @discardableResult
        mutating func place(_ media: MediaClip, frames: Range<Int>) throws -> UUID {
            let placed = project.importClip(media, intoTimeline: timelineID)
            let id = try #require(placed).clipID
            let (start, end) = (time(frames.lowerBound), time(frames.upperBound))
            project.editClip(id, in: timelineID) { clip in
                clip.startOffset = start
                clip.trimStart = start
                clip.trimEnd = end
            }
            return id
        }

        /// What is planned with the renders there are, as its first frame,
        /// how many it has, and the frame of a render it plays from.
        func planned() async throws -> [(start: Int, count: Int, from: Int?)] {
            try await segments().map { segment in
                let start = Int((segment.range.start.seconds / frame.seconds).rounded())
                let count = Int((segment.range.duration.seconds / frame.seconds).rounded())
                let isThere = segment.isRendered(in: cache.finishedKeys())
                return (start, count, isThere ? segment.part?.frame ?? 0 : nil)
            }
        }

        func segments() async throws -> [RenderSegment] {
            try await CompositionExporter.buildComposedTimeline(
                for: project, timelineID: timelineID, forPreview: true, planningWith: cache
            ).segments.filter(\.needsRender)
        }

        /// Renders whatever has no render, as the scheduler does.
        func renderRest() async throws {
            let composed = try await CompositionExporter.buildComposedTimeline(for: project, timelineID: timelineID)
            let finished = cache.finishedKeys()
            for segment in try await segments() where !segment.isRendered(in: finished) {
                try await SegmentRenderer.render(segment, from: composed, into: cache)
            }
        }

        /// The gray of each frame, drawn from the clips or the renders.
        func grays(fromRenders: Bool) async throws -> [Int] {
            let composed = try await CompositionExporter.buildComposedTimeline(
                for: project, timelineID: timelineID, forPreview: true, cache: fromRenders ? cache : nil
            )
            if fromRenders { #expect(!composed.cachedKeys.isEmpty) }
            let generator = AVAssetImageGenerator(asset: composed.composition)
            generator.videoComposition = composed.videoComposition
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            var grays: [Int] = []
            for index in 0..<Self.frames {
                let image = try await generator.image(at: time(index)).image
                var pixel = [UInt8](repeating: 0, count: 4)
                let context = try #require(CGContext(
                    data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
                grays.append(Int(pixel[1]))
            }
            return grays
        }
    }

    private func expectSame(_ stack: Stack) async throws {
        let live = try await stack.grays(fromRenders: false)
        let played = try await stack.grays(fromRenders: true)
        let apart = zip(live, played).map { abs($0 - $1) }
        // Encoded once more, a gray comes out a level or two off.
        #expect(apart.allSatisfy { $0 <= 4 }, "\(apart)")
    }

    @Test(arguments: [24, 23.976, 29.97, 59.94])
    func aClipOverTheMiddleHasOnlyThatRenderedAgain(rate: Double) async throws {
        var stack = try await Stack(rate: rate)
        defer { stack.cleanUp() }
        try await stack.renderRest()

        let covering = try stack.place(stack.over, frames: 21..<45)
        stack.project.setOpacity(50, ofClip: covering, in: stack.timelineID)
        let planned = try await stack.planned()
        #expect(planned.map(\.start) == [0, 21, 45])
        #expect(planned.map(\.count) == [21, 24, 27])
        #expect(planned.map(\.from) == [0, nil, 45])

        // Joined to the rest once it is rendered, every frame its own.
        try await stack.renderRest()
        #expect(try await stack.planned().allSatisfy { $0.from != nil })
        try await expectSame(stack)

        // Moved over, only what it now covers is missing.
        let (start, end) = (stack.time(25), stack.time(49))
        stack.project.editClip(covering, in: stack.timelineID) { clip in
            clip.startOffset = start
            clip.trimStart = start
            clip.trimEnd = end
        }
        let moved = try await stack.planned()
        #expect(moved.filter { $0.from == nil }.map(\.start) == [45])
        #expect(moved.filter { $0.from == nil }.map(\.count) == [4])
    }

    @Test func aNestedTimelinePartlyCoveredKeepsTheRestOfItsRender() async throws {
        var stack = try await Stack()
        defer { stack.cleanUp() }
        let t = stack.timelineID, clips: Set<UUID> = [stack.bottom, stack.top]
        let nested = stack.project.nestClips(clips, in: t, named: "Nested")
        #expect(nested != nil)
        try await stack.renderRest()
        #expect(try await stack.planned().map(\.from) == [0])

        let covering = try stack.place(stack.over, frames: 48..<60)
        stack.project.setOpacity(50, ofClip: covering, in: t)
        let planned = try await stack.planned()
        #expect(planned.map(\.start) == [0, 48, 60])
        #expect(planned.map(\.from) == [0, nil, 60])
        try await stack.renderRest()
        try await expectSame(stack)
    }

    @Test func aClipMadeLongerUnderAnotherHasOnlyTheNewPartRendered() async throws {
        var stack = try await Stack()
        defer { stack.cleanUp() }
        let end = stack.time(40), whole = stack.time(72)
        stack.project.editClip(stack.bottom, in: stack.timelineID) { $0.trimEnd = end }
        try await stack.renderRest()
        stack.project.editClip(stack.bottom, in: stack.timelineID) { $0.trimEnd = whole }
        let planned = try await stack.planned()
        #expect(planned.map(\.start) == [0, 40])
        #expect(planned.map(\.from) == [0, nil])
        try await stack.renderRest()
        try await expectSame(stack)
    }

    /// A frame with a trail shows how the clip was a while before, so it
    /// isn't taken for one drawn when the clip was elsewhere then.
    @Test func aFrameIsKeyedByTheOtherMomentsItDraws() async throws {
        var stack = try await Stack()
        defer { stack.cleanUp() }
        let trail = stack.time(4), at = { [stack] in stack.time($0) }
        stack.project.editClip(stack.top, in: stack.timelineID) { $0.shutter.trails = Trails(count: 1, delay: trail) }
        func fade(_ to: Double) {
            var effect = Effect(kind: .transform, controls: [EffectControl(kind: .opacity)])
            effect.controls[0].number = AnimatedValue(ComponentValue(values: [50]), keyframes: [
                Keyframe(time: at(20), value: ComponentValue(values: [to]), hold: true),
                Keyframe(time: at(21), value: ComponentValue(values: [50]), hold: true),
            ])
            stack.project.editClip(stack.top, in: stack.timelineID) { $0.effects = [effect] }
        }
        func frames() async throws -> [FrameKey] { try await stack.segments().flatMap(\.frames) }
        fade(80)
        let before = try await frames()
        fade(90)
        let after = try await frames()
        #expect(before.count == Stack.frames)
        let changed = zip(before, after).enumerated().filter { $1.0 != $1.1 }.map(\.offset)
        #expect(changed.contains(20))
        #expect(changed.contains(24))
        #expect(!changed.contains(30))
    }

    @Test func framesAreKeptBesideTheirRenderAndGoWithIt() async throws {
        let stack = try await Stack()
        defer { stack.cleanUp() }
        let keys = (0..<5).map { FrameKey(high: $0, low: .max - $0) }
        #expect(FrameKey.keys(in: FrameKey.data(keys)) == keys)
        #expect(FrameKey.keys(in: Data(count: 17)) == nil)

        try Data(count: 10).write(to: stack.cache.partialURL(for: "a"))
        try stack.cache.finish("a", frames: keys)
        #expect(stack.cache.frames(of: "a") == keys)

        // Another launch reads them from there.
        let renders = RenderFrames()
        renders.update(finished: ["a"], in: stack.cache)
        let wanted = [FrameKey(high: 9, low: 9)] + keys[2...] + [FrameKey(high: 8, low: 8)]
        #expect(renders.runs(of: wanted) == [
            .init(frames: 0..<1, part: nil), .init(frames: 1..<4, part: RenderPart(render: "a", frame: 2)), .init(frames: 4..<5, part: nil),
        ])
        stack.cache.remove(["a"])
        #expect(stack.cache.frames(of: "a") == nil)
        renders.update(finished: [], in: stack.cache)
        #expect(renders.runs(of: wanted) == nil)
    }

    /// The render a part was to play from can go meanwhile; the part is
    /// then rendered under a name of its own, never as that render.
    @MainActor @Test func aPartWhoseRenderIsGoneIsRenderedOnItsOwn() {
        let scheduler = RenderScheduler()
        let second = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        var segment = RenderSegment(range: second, key: "own", needsRender: true, clipIDs: [])
        segment.part = RenderPart(render: "other", frame: 12)
        scheduler.update(project: .empty, timelineID: UUID(), segments: [segment])
        #expect(scheduler.pending.map(\.key) == ["own"])
        #expect(segment.isRendered(in: ["other"]))
        #expect(segment.isRendered(in: ["own"]))
        #expect(segment.renderKeys == ["own", "other"])
    }
}
