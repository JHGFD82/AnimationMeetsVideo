import QuartzCore
import SwiftUI

/// Draws a dragged clip leaning into its move, the edge going first raised
/// toward the eye (docs/interface-motion.md, "Clips lean"). Flat, it draws
/// the clip as it is.
struct ClipLean: GeometryEffect {
    /// About the clip's upright middle, in degrees: positive when it goes
    /// right.
    var degrees: Double

    nonisolated var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }

    nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
        guard degrees != 0, size.width > 0 else { return ProjectionTransform() }
        return ProjectionTransform(Self.transform(degrees: degrees, size: size))
    }

    /// Whether clips lean, asked at each move; a test sets its own answer.
    @MainActor static var isOn: () -> Bool = { Design.Motion.allowsMoves }

    /// The most a clip leans, and the most its edge is raised, in points: a
    /// long clip leans less, or its ends would reach over its neighbors.
    private static let most = 16.0, rise = 30.0
    /// The pointer's speed, in points a second, that leans a clip the most,
    /// and the one under which it lies flat.
    private static let fastest = 1_200.0, slowest = 80.0

    /// How a clip `width` wide leans when dragged at `velocity`, points a
    /// second to the right, in whole degrees, so that a drag at about one
    /// speed doesn't redraw it at each event.
    static func degrees(velocity: CGFloat, width: CGFloat) -> Double {
        guard abs(velocity) >= slowest, width > 0 else { return 0 }
        let limit = min(most, asin(min(1, rise / (width / 2))) * 180 / .pi)
        return (limit * max(-1, min(1, velocity / fastest))).rounded()
    }

    nonisolated static func transform(degrees: Double, size: CGSize) -> CATransform3D {
        var depth = CATransform3DIdentity
        depth.m34 = -1 / max(240, size.width)
        let turn = CATransform3DRotate(depth, -degrees * .pi / 180, 0, 1, 0)
        let centered = CATransform3DConcat(CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0), turn)
        return CATransform3DConcat(centered, CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
    }
}

extension View {
    /// Leans a clip by `degrees`, going from one lean to the next by itself
    /// and animating nothing else of it. Where the clip is for clicks and
    /// drops doesn't change.
    func clipLean(_ degrees: Double) -> some View {
        animation(Design.Motion.respecting(Design.Motion.glide)) { $0.modifier(ClipLean(degrees: degrees).ignoredByLayout()) }
    }
}
