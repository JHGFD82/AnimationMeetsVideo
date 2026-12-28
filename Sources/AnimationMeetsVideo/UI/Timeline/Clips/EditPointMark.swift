import CoreMedia
import SwiftUI

/// Marks what the Trim tool's keys move: a yellow bracket on the side of
/// the edit point that is picked, opening into its clip, or one on each
/// side for a cut that rolls.
struct EditPointMark: View {
    let edit: TrimEdit
    let height: CGFloat

    /// How far a bracket's arms reach into its clip.
    static let reach: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            var path = Path()
            for (arm, isShown) in [(-Self.reach, opensLeft), (Self.reach, opensRight)] where isShown {
                let spine = size.width / 2 + (arm < 0 ? -1.5 : 1.5)
                path.move(to: CGPoint(x: spine + arm, y: 1.5))
                path.addLine(to: CGPoint(x: spine, y: 1.5))
                path.addLine(to: CGPoint(x: spine, y: size.height - 1.5))
                path.addLine(to: CGPoint(x: spine + arm, y: size.height - 1.5))
            }
            context.stroke(path, with: .color(.black.opacity(0.6)), lineWidth: 5)
            context.stroke(path, with: .color(Design.snap), lineWidth: 3)
        }
        .frame(width: 2 * Self.reach + 6, height: height)
        .offset(x: -Self.reach - 3)
        .allowsHitTesting(false)
        // Picking one with the keys says so (`TimelineView.pickEditPoint`).
        .accessibilityHidden(true)
    }

    /// Whether the clip before the point is trimmed, and the one after it.
    private var opensLeft: Bool {
        switch edit {
        case .ripple(.trailing), .roll: true
        case .ripple(.leading), .slide: false
        }
    }

    private var opensRight: Bool {
        switch edit {
        case .ripple(.leading), .roll: true
        case .ripple(.trailing), .slide: false
        }
    }

    /// Where the point is in the row.
    static func x(of edit: TrimEdit, on clip: TimelineClip, pixelsPerSecond: CGFloat) -> CGFloat {
        let time = switch edit {
        case .ripple(.trailing), .roll(.trailing): clip.endOffset
        case .ripple(.leading), .roll(.leading), .slide: clip.startOffset
        }
        return CGFloat(time.seconds) * pixelsPerSecond
    }
}
