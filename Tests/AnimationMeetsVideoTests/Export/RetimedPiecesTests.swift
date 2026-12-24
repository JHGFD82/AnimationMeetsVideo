import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where the pieces a clip whose speed changes is played in meet
/// (`CompositionExporter.retimedEdges`).
@Suite struct RetimedPiecesTests {
    private func time(_ frames: Double) -> CMTime { CMTime(value: Int64((frames * 10_000).rounded()), timescale: 240_000) }

    private func frames(of clip: TimelineClip) -> [Double] {
        CompositionExporter.retimedEdges(
            of: clip, over: CMTimeRange(start: clip.startOffset, end: clip.endOffset), frameDuration: CMTime(value: 1, timescale: 24)
        ).map { ($0.seconds * 24 * 1000).rounded() / 1000 }
    }

    /// A hold keyframe's step in the middle of a frame ends a piece there,
    /// and the pieces after it start on frames again.
    @Test func piecesKeepToTheFramesAfterAStep() {
        for sign in [1.0, -1] {
            var clip = TimelineClip(source: .media(UUID()), startOffset: time(100), trimStart: time(40), trimEnd: time(49.75))
            clip.time.speed = AnimatedValue(100 * sign, keyframes: [
                Keyframe(time: time(40), value: 100 * sign, hold: true), Keyframe(time: time(45.5), value: 50 * sign, hold: true),
            ])
            let step = sign > 0 ? 105.5 : 108.5
            #expect(frames(of: clip) == ((100...114).map(Double.init) + [step]).sorted())
        }
    }
}
