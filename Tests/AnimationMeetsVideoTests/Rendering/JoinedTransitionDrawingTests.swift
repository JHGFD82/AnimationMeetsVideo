import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Transitions drawn from two whole pictures between clips that meet at a
/// cut, where one of them is see-through: neither shows through the other.
@Suite struct JoinedTransitionDrawingTests {
    private static let kinds = TransitionKind.allCases.filter(\.drawsTwoPictures)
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
}
