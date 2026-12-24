import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

/// Which loop points of a looped clip have a handle under the Loop tool,
/// and how wide it is.
@MainActor
@Suite struct LoopPointHandleTests {
    /// Seven seconds of two-second iterations, from one second.
    private var clip: TimelineClip {
        var clip = TimelineClip(
            source: .media(UUID()), startOffset: CMTime(value: 1, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 7, timescale: 1)
        )
        clip.loop = ClipLoop(start: .zero, length: CMTime(value: 2, timescale: 1))
        return clip
    }

    private func points(_ clip: TimelineClip, at pixelsPerSecond: CGFloat, in visibleX: ClosedRange<CGFloat>) -> Range<Int> {
        ClipBlockView.draggableLoopPoints(of: clip, pixelsPerSecond: pixelsPerSecond, visibleX: visibleX)
    }

    @Test func onlyThoseInViewHaveOne() {
        #expect(points(clip, at: 50, in: 0...2000) == 1..<4)
        #expect(points(clip, at: 50, in: -.infinity ... .infinity) == 1..<4)
        // The points are at 150, 250 and 350.
        #expect(points(clip, at: 50, in: 200...300) == 2..<3)
        #expect(points(clip, at: 50, in: 260...340).isEmpty)
    }

    @Test func thoseTooCloseTogetherHaveNone() {
        #expect(points(clip, at: 5, in: 0...2000).isEmpty)
        var plain = clip
        plain.loop = nil
        #expect(points(plain, at: 50, in: 0...2000).isEmpty)
    }

    @Test func aHandleLeavesRoomToGrabTheClip() {
        #expect(ClipBlockView.loopPointHandleWidth(forIterationWidth: 100) == 8)
        #expect(ClipBlockView.loopPointHandleWidth(forIterationWidth: 12) == 4)
    }
}
