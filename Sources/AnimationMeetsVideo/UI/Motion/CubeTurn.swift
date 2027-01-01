import CoreGraphics
import QuartzCore

/// The cube a panel's tabs are sides of, turned a quarter to show another:
/// where its two sides in sight stand, with no drawing in it.
///
/// The side in front is exactly where the panel is, before and after, so
/// the pictures on it line up with the panel to the pixel.
struct CubeTurn: Equatable {
    /// How wide the panel, and so the cube, is.
    var width: CGFloat
    /// To a tab further along, which comes in from the right; to one before,
    /// from the left.
    var isForward: Bool

    /// How far off it is looked at from, in widths: far enough that the
    /// panel's edge doesn't bulge as it comes round.
    private static let distance: CGFloat = 4
    /// How dark a side turned fully away is.
    static let shade = 0.55

    /// The cube's turn about its upright axis once it is done, in radians.
    var end: Double { isForward ? -.pi / 2 : .pi / 2 }

    /// Looks at the cube with its front where the panel is, for the layer
    /// it stands in (`sublayerTransform`).
    var camera: CATransform3D {
        var depth = CATransform3DIdentity
        depth.m34 = -1 / (width * Self.distance)
        return CATransform3DTranslate(depth, 0, 0, -width / 2)
    }

    /// The side in front as the turn begins, on the cube.
    var outgoing: CATransform3D { CATransform3DMakeTranslation(0, 0, width / 2) }

    /// The side in front once it has ended.
    var incoming: CATransform3D {
        CATransform3DTranslate(CATransform3DMakeRotation(-end, 0, 1, 0), 0, 0, width / 2)
    }

    /// Where `x`, from the middle of a side, is seen across the panel, from
    /// its middle, with the cube turned by `angle`.
    func seen(_ x: CGFloat, on side: CATransform3D, at angle: Double) -> CGFloat {
        let all = CATransform3DConcat(CATransform3DConcat(side, CATransform3DMakeRotation(angle, 0, 1, 0)), camera)
        return (x * all.m11 + all.m41) / (x * all.m14 + all.m44)
    }
}
