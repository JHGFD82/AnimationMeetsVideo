import CoreGraphics
import Testing
@testable import AnimationMeetsVideo

@Suite struct FootageAspectsTests {
    @Test func aShapeIsWidthOverHeightAsShown() {
        #expect(FootageAspects.ratio(of: CGSize(width: 1920, height: 1080)) == 1920.0 / 1080)
        #expect(FootageAspects.ratio(of: .zero) == nil)
    }

    /// A phone's portrait clip is stored landscape and turned upright.
    @Test func aTurnedTrackIsShownTurned() throws {
        let turned = CGAffineTransform(rotationAngle: .pi / 2)
        let ratio = try #require(FootageAspects.ratio(of: CGSize(width: 1920, height: 1080), transform: turned))
        #expect(abs(ratio - 1080.0 / 1920) < 1e-6)
    }

    /// A widescreen DVD's 720×480, stored 3:2 with 32:27 pixels, is shown
    /// 16:9.
    @Test func pixelsThatArentSquareAreStretched() throws {
        let stretch = CGAffineTransform(scaleX: 32.0 / 27, y: 1)
        let ratio = try #require(FootageAspects.ratio(of: CGSize(width: 720, height: 480), transform: stretch))
        #expect(abs(ratio - 16.0 / 9) < 1e-6)
    }
}
