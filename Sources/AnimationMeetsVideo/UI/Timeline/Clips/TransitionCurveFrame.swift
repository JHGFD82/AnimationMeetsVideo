import SwiftUI

/// Maps a transition curve onto a transition's area of a clip: time runs
/// left to right, and up is how much of the clip shows, so a way out's
/// curve is drawn falling, the same shape as its wedge.
struct TransitionCurveFrame {
    let size: CGSize
    let edge: TransitionEdge
    /// Room above and below the curve so points at the ends can be grabbed.
    var inset: CGFloat = 6

    private var plotHeight: CGFloat { max(1, size.height - 2 * inset) }
    private var sign: CGFloat { edge == .leading ? 1 : -1 }

    func screen(_ point: CGPoint) -> CGPoint {
        let shown = edge == .leading ? point.y : 1 - point.y
        return CGPoint(x: point.x * size.width, y: inset + (1 - shown) * plotHeight)
    }

    func curve(_ location: CGPoint) -> CGPoint {
        let shown = 1 - (location.y - inset) / plotHeight
        return CGPoint(x: location.x / max(1, size.width), y: edge == .leading ? shown : 1 - shown)
    }

    func screen(_ handle: CGVector) -> CGVector {
        CGVector(dx: handle.dx * size.width, dy: -sign * handle.dy * plotHeight)
    }

    func curve(_ offset: CGVector) -> CGVector {
        CGVector(dx: offset.dx / max(1, size.width), dy: -sign * offset.dy / plotHeight)
    }

    /// The curve as a path, drawn exactly with its bezier segments.
    func path(of curve: TransitionCurve) -> Path {
        var path = Path()
        for index in 0..<curve.segmentCount {
            let (p0, p1, p2, p3) = curve.controlPoints(ofSegment: index)
            if index == 0 { path.move(to: screen(p0)) }
            path.addCurve(to: screen(p3), control1: screen(p1), control2: screen(p2))
        }
        return path
    }
}
