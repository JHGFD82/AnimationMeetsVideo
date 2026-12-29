import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Transitions between clips that meet at a cut, where one of them is
/// see-through: neither shows through the other, and solid clips go over to
/// each other as if drawn one over the other.
@Suite struct JoinedTransitionDrawingTests {
    private static let kinds = TransitionKind.allCases.filter { !$0.isAudio }
    /// Those that act on the clip's own picture.
    private static let ownKinds = kinds.filter { !$0.drawsTwoPictures }
    private static let second = CMTime(value: 1, timescale: 1)
    private static let green = CompositorHarness.Color(0, 1, 0, 1)
    private static let red = CompositorHarness.Color(1, 0, 0, 1)
    /// Blue at half opacity over the green layer, with none of the red clip.
    private static let settled = CompositorHarness.Color(0, 0.5, 0.5, 1)

    /// The middle of the frame at `time`: a green layer, and over it a red
    /// clip meeting a blue one at half opacity, whose transition of `kind`
    /// at `edge` takes a second from 0.
    private func middle(_ kind: TransitionKind, at edge: TransitionEdge, _ time: Double) throws -> CompositorHarness.Color {
        var harness = CompositorHarness()
        try harness.addSolid(track: 1, Self.green)
        try harness.addSolid(track: 2, Self.red)
        try harness.addSolid(track: 3, CompositorHarness.Color(0, 0, 1, 0.5))
        let layer = UUID()
        var timed = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: Self.second)
        timed.setTransition(ClipTransition(kind: kind, duration: Self.second), at: edge)
        var blue = CompositorHarness.clip(track: 3, layer: layer)
        blue.stack.edges = EdgeTransitions(clip: timed, frameSize: harness.size)
        let drawn = try harness.draw(
            [blue, CompositorHarness.clip(track: 2, layer: layer), CompositorHarness.clip(track: 1)],
            at: CMTime(seconds: time, preferredTimescale: 60_000)
        )
        return harness.pixel(drawn, x: 8, y: 4)
    }

    @Test func aCrossZoomLeavesNoneOfTheClipBeforePastTheMiddle() throws {
        #expect(close(try middle(.crossZoom, at: .leading, 0), Self.red))
        #expect(close(try middle(.crossZoom, at: .leading, 0.8), Self.settled, tolerance: 0.02))
    }

    /// `color` as `kind` shows it a moment from its end: Ripple lightens
    /// the picture for as long as it runs.
    private func shown(_ color: CompositorHarness.Color, by kind: TransitionKind) -> CompositorHarness.Color {
        kind == .ripple ? color + (CompositorHarness.Color(repeating: 1) - color) * 0.25 : color
    }

    @Test(arguments: kinds) func aWayInEndsWithoutTheClipBefore(kind: TransitionKind) throws {
        #expect(close(try middle(kind, at: .leading, 0.9999), shown(Self.settled, by: kind), tolerance: 0.03))
    }

    /// Matte Wipe's noise uncovers some of the picture after at once.
    @Test(arguments: kinds.filter { $0 != .matteWipe }) func aWayOutStartsWithoutTheClipAfter(kind: TransitionKind) throws {
        #expect(close(try middle(kind, at: .trailing, 0.0001), shown(Self.settled, by: kind), tolerance: 0.03))
        #expect(close(try middle(kind, at: .trailing, 0.9999), shown(Self.red, by: kind), tolerance: 0.03))
    }

    @Test func halfwayThroughADissolveHalfOfEachIsThere() throws {
        // Half of red alone, and half of what is there once it has gone.
        #expect(close(try middle(.crossDissolve, at: .leading, 0.5), CompositorHarness.Color(0.5, 0.25, 0.25, 1)))
        #expect(close(try middle(.crossDissolve, at: .trailing, 0.5), CompositorHarness.Color(0.5, 0.25, 0.25, 1)))
    }

    @Test func aNestedTimelinePassingThroughLetsTheClipBeforeGoToo() throws {
        var harness = CompositorHarness()
        try harness.addSolid(track: 1, Self.green)
        try harness.addSolid(track: 2, Self.red)
        try harness.addSolid(track: 3, CompositorHarness.Color(0, 0, 1, 0.5))
        let layer = UUID()
        var timed = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: Self.second)
        timed.setTransition(ClipTransition(kind: .crossDissolve, duration: Self.second), at: .leading)
        var nested = CompositorHarness.group([CompositorHarness.clip(track: 3)], passThrough: true)
        nested.layerID = layer
        nested.stack.edges = EdgeTransitions(clip: timed, frameSize: harness.size)
        let clips = [nested, CompositorHarness.clip(track: 2, layer: layer), CompositorHarness.clip(track: 1)]
        for (time, color) in [(0, Self.red), (0.5, CompositorHarness.Color(0.5, 0.25, 0.25, 1)), (0.9999, Self.settled)] {
            let drawn = try harness.draw(clips, at: CMTime(seconds: time, preferredTimescale: 60_000))
            #expect(close(harness.pixel(drawn, x: 8, y: 4), color), "at \(time)")
        }
    }

    /// Solid clips meeting at a cut, against the clip drawn over the other
    /// as one on a layer of its own is: in the frame, reaching past it, and
    /// blurred as they move.
    @Test(arguments: ownKinds, [TransitionEdge.leading, .trailing]) func solidClipsAreDrawnOneOverTheOther(
        kind: TransitionKind, edge: TransitionEdge
    ) throws {
        var harness = CompositorHarness(size: CGSize(width: 64, height: 32))
        try harness.addSolid(track: 1, Self.green)
        try harness.addPicture(track: 2) { x, y in CompositorHarness.Color(Float(1 - x), 0, Float(y), 1) }
        try harness.addPicture(track: 3) { x, y in CompositorHarness.Color(Float(x), Float(y), 1, 1) }
        var timed = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: Self.second)
        timed.setTransition(ClipTransition(kind: kind, duration: Self.second), at: edge)
        let layer = UUID()
        let past = CGAffineTransform(translationX: 32, y: 16).scaledBy(x: 1.25, y: 1.25).translatedBy(x: -32, y: -16)
        for (base, blurs) in [(CGAffineTransform.identity, false), (past, false), (.identity, true)] {
            func clips(on over: UUID) -> [DrawClip] {
                var clip = CompositorHarness.clip(track: 3, frame: harness.size, base: base, layer: over)
                clip.stack.edges = EdgeTransitions(clip: timed, frameSize: harness.size)
                if blurs {
                    clip.stack.frameDuration = CMTime(value: 1, timescale: 24)
                    clip.stack.shutter.motionBlur = MotionBlur(angle: 360, samples: 8)
                }
                return [
                    clip, CompositorHarness.clip(track: 2, frame: harness.size, layer: layer),
                    CompositorHarness.clip(track: 1, frame: harness.size),
                ]
            }
            for time in [0.02, 0.3, 0.5, 0.71, 0.98] {
                let at = CMTime(seconds: time, preferredTimescale: 60_000)
                let joined = try harness.draw(clips(on: layer), at: at), stacked = try harness.draw(clips(on: UUID()), at: at)
                // Not the frame's outermost columns: at some places Core Image
                // draws an enlarged picture a tenth see-through there, joined
                // or not (F255).
                let inner = joined.indices.filter { !($0 % 64 == 0 || $0 % 64 == 63) }
                let off = inner.map { i in (0..<4).map { abs(joined[i][$0] - stacked[i][$0]) }.max() ?? 0 }.max() ?? 0
                #expect(off < 0.012, "at \(time), past \(base != .identity), blurred \(blurs)")
            }
        }
    }
}
