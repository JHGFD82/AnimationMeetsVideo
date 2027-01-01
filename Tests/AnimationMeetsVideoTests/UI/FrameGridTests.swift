import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

@Suite struct FrameGridTests {
    @Test func fadesInOnlyOnceFramesCanBeToldApart() {
        #expect(FrameGridOverlay.strength(pixelsPerFrame: 2) == 0)
        #expect(FrameGridOverlay.strength(pixelsPerFrame: 6) == 0)
        #expect(FrameGridOverlay.strength(pixelsPerFrame: 11) == 0.5)
        #expect(FrameGridOverlay.strength(pixelsPerFrame: 16) == 1)
        #expect(FrameGridOverlay.strength(pixelsPerFrame: 80) == 1)
    }

    @Test func aBeatOnAFrameHasNoGap() {
        let frame = 1.0 / 24
        #expect(FrameGridOverlay.frame(ofBeatAt: 3 * frame, frameSeconds: frame, framing: BeatFraming()) == nil)
        #expect(FrameGridOverlay.frame(ofBeatAt: 0, frameSeconds: frame, framing: BeatFraming()) == nil)
    }

    @Test func aBeatBetweenFramesGoesWhereTheProjectSays() throws {
        let frame = 1.0 / 24
        // 14.9 frames in: past 80% of the 14th, so the 15th.
        let later = try #require(FrameGridOverlay.frame(ofBeatAt: 14.9 * frame, frameSeconds: frame, framing: BeatFraming()))
        #expect(abs(later - 15 * frame) < 1e-9)
        // 26.7 frames in: the 26th, though the 27th is nearer.
        let earlier = try #require(FrameGridOverlay.frame(ofBeatAt: 26.7 * frame, frameSeconds: frame, framing: BeatFraming()))
        #expect(abs(earlier - 26 * frame) < 1e-9)
    }
}

@Suite struct BeatTickShapeTests {
    @Test func aBeatOnAFrameKeepsItsLine() {
        #expect(BeatMarkerOverlay.tickShape(beatX: 40, frameX: nil) == .line(x: 40))
        // Under a point away: no room for a triangle.
        #expect(BeatMarkerOverlay.tickShape(beatX: 40, frameX: 40.6) == .line(x: 40.6))
    }

    /// The upright, and the line through the layers, are where the cut goes;
    /// the point is where the beat is.
    @Test func itStandsOnTheFrameAndPointsAtTheBeat() throws {
        let shape = BeatMarkerOverlay.tickShape(beatX: 40, frameX: 46)
        #expect(shape.standsAt == 46)
        let wedge = try #require(shape.wedge(from: 0, to: 9))
        #expect(wedge.contains(CGPoint(x: 45.5, y: 2)) && !wedge.contains(CGPoint(x: 41, y: 2)))
        #expect(wedge.contains(CGPoint(x: 41, y: 8.9)))
        #expect(BeatMarkerOverlay.tickShape(beatX: 40, frameX: nil).wedge(from: 0, to: 9) == nil)
    }

    @Test func aBeatBetweenFramesLeansToItsFrame() {
        // Its frame after it, then before it.
        #expect(BeatMarkerOverlay.tickShape(beatX: 40, frameX: 46) == .triangle(beatX: 40, frameX: 46))
        #expect(BeatMarkerOverlay.tickShape(beatX: 40, frameX: 32) == .triangle(beatX: 40, frameX: 32))
    }
}
