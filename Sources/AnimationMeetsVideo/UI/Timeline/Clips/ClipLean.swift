import AppKit
import SwiftUI

/// Draws a clip as it is held: where it is, or picked up by a move, raised
/// off its track and leaning the way it goes, its top ahead of its foot
/// (docs/interface-motion.md, "Clips lean").
///
/// One effect for both, in place of the offset that raised it: every clip
/// has it all the time, and another on each of an episode's clips showed in
/// what a zoom takes.
///
/// A slant, and not a turn in depth: a clip is some 40 points tall, and
/// turned as far as 16 degrees its near edge grew by a point or two.
struct ClipLean: GeometryEffect, Equatable {
    var isLifted: Bool
    /// How far from upright, positive when it goes right.
    var degrees: Double
    /// How far up it is drawn, as it goes between its track and off it.
    private var raise: Double

    init(isLifted: Bool, degrees: Double) {
        self.isLifted = isLifted
        self.degrees = degrees
        raise = isLifted ? 3 : 0
    }

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(degrees, raise) }
        set { (degrees, raise) = (newValue.first, newValue.second) }
    }

    nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(Self.transform(degrees: degrees, height: size.height).concatenating(CGAffineTransform(translationX: 0, y: -raise)))
    }

    /// Whether clips lean, asked at each move; a test sets its own answer.
    @MainActor static var isOn: () -> Bool = { Design.Motion.allowsMoves }

    /// The most a clip leans, in degrees, and the most its top is ahead of
    /// its foot, in points: a tall one leans less.
    private static let most = 14.0
    nonisolated static let reach = 14.0
    /// The speed, in points a second, that gets a clip three quarters of
    /// the way there, so that it shows at the speeds clips are dragged at,
    /// and the one under which it stands upright.
    private static let brisk = 450.0, slowest = 40.0

    /// How a clip dragged at `velocity`, points a second to the right,
    /// leans: in whole degrees, so that a drag at about one speed doesn't
    /// redraw it at each event.
    static func degrees(velocity: CGFloat) -> Double {
        abs(velocity) < slowest ? 0 : (most * tanh(velocity / brisk)).rounded()
    }

    /// How far the top of something `height` tall is ahead of its foot.
    nonisolated static func lead(degrees: Double, height: CGFloat) -> CGFloat {
        (tan(degrees * .pi / 180) * height).clamped(between: -reach, and: reach)
    }

    /// Leans about the middle, from the top down: what is dragged stays
    /// under the pointer, and its edges are as far out at the top as they
    /// are in at the foot.
    nonisolated static func transform(degrees: Double, height: CGFloat) -> CGAffineTransform {
        guard degrees != 0, height > 0 else { return .identity }
        let lead = lead(degrees: degrees, height: height)
        return CGAffineTransform(a: 1, b: 0, c: -lead / height, d: 1, tx: lead / 2, ty: 0)
    }

    /// `image` leaning, for a drag the system draws. Wider than it by
    /// `reach`, half at each side, whichever way it leans.
    nonisolated static func picture(_ image: NSImage, degrees: Double) -> NSImage {
        let size = image.size
        return NSImage(size: CGSize(width: size.width + reach, height: size.height), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: reach / 2, y: 0)
            // Drawn from the foot up, so the other way about.
            context.concatenate(transform(degrees: -degrees, height: size.height))
            image.draw(in: CGRect(origin: .zero, size: size))
            return true
        }
    }
}
