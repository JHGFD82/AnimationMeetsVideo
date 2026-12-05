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
        #expect(FrameGridOverlay.nearestFrame(toSeconds: 3 * frame, frameSeconds: frame) == nil)
        #expect(FrameGridOverlay.nearestFrame(toSeconds: 0, frameSeconds: frame) == nil)
    }

    @Test func aBeatBetweenFramesGoesToTheNearest() throws {
        let frame = 1.0 / 24
        // 14.7 frames in: the 15th is nearer, after the beat.
        let later = try #require(FrameGridOverlay.nearestFrame(toSeconds: 14.7 * frame, frameSeconds: frame))
        #expect(abs(later - 15 * frame) < 1e-9)
        // 26.4 frames in: the 26th, before it.
        let earlier = try #require(FrameGridOverlay.nearestFrame(toSeconds: 26.4 * frame, frameSeconds: frame))
        #expect(abs(earlier - 26 * frame) < 1e-9)
    }
}
