import CoreGraphics
import QuartzCore
import Testing
@testable import AnimationMeetsVideo

/// The viewer stretches a Half or Quarter picture, rounded to even pixels,
/// back to the frame's box the handles are drawn round, and fits a
/// picture of another shape inside it (`ViewerDisplay.gravity`).
@Suite struct ViewerDisplayGravityTests {
    /// Frame sizes whose reduced pictures are off their shape, and some
    /// that aren't.
    private static let frames: [CGSize] = [
        CGSize(width: 1920, height: 1080), CGSize(width: 2048, height: 858), CGSize(width: 320, height: 181),
        CGSize(width: 1080, height: 1350), CGSize(width: 321, height: 181), CGSize(width: 1000, height: 562),
        CGSize(width: 720, height: 486), CGSize(width: 99, height: 1001), CGSize(width: 4096, height: 1716),
    ]

    @Test(arguments: frames)
    func aReducedPictureFillsTheFramesBox(frame: CGSize) {
        for scale in [PreviewLevel.full.scale, PreviewLevel.half.scale, PreviewLevel.quarter.scale] {
            let picture = ComposedTimeline.reducedSize(frame, scale: scale)
            // At Fit, zoomed out and zoomed in.
            for zoom in [0.37, 1, 3.2] {
                let bounds = CGSize(width: frame.width * zoom, height: frame.height * zoom)
                let gravity = ViewerDisplay.gravity(showing: picture, in: bounds)
                #expect(gravity == .resize, "\(picture) in \(bounds)")
            }
        }
    }

    @Test func aRoundingThatMattersIsStretchedOut() {
        // 80×46 for 320×181: 1.6% off the frame's shape.
        let picture = ComposedTimeline.reducedSize(CGSize(width: 320, height: 181), scale: PreviewLevel.quarter.scale)
        #expect(picture == CGSize(width: 80, height: 46))
        #expect(ViewerDisplay.gravity(showing: picture, in: CGSize(width: 1000, height: 565.625)) == .resize)
    }

    @Test func aPictureOfAnotherShapeKeepsIt() {
        let wide = CGSize(width: 1920, height: 1080)
        #expect(ViewerDisplay.gravity(showing: wide, in: CGSize(width: 500, height: 500)) == .resizeAspect)
        #expect(ViewerDisplay.gravity(showing: wide, in: CGSize(width: 1000, height: 540)) == .resizeAspect)
        #expect(ViewerDisplay.gravity(showing: CGSize(width: 960, height: 540), in: CGSize(width: 1000, height: 1000)) == .resizeAspect)
    }
}
