import SwiftUI

extension ToneHistogram {
    /// One channel's histogram as a shape standing on the bottom of
    /// `plot`, black at its left and white at its right.
    func shape(of tint: CurveTint, in plot: CGRect) -> Path {
        let heights = heights(of: tint), width = plot.width / CGFloat(max(heights.count, 1))
        return Path { path in
            path.move(to: CGPoint(x: plot.minX, y: plot.maxY))
            for (step, height) in heights.enumerated() {
                let y = plot.maxY - CGFloat(height) * plot.height
                path.addLine(to: CGPoint(x: plot.minX + CGFloat(step) * width, y: y))
                path.addLine(to: CGPoint(x: plot.minX + CGFloat(step + 1) * width, y: y))
            }
            path.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            path.closeSubpath()
        }
    }
}

extension CurveTint {
    /// The color a channel's line and histogram are drawn in.
    var color: Color {
        switch self {
        case .white: Design.textPrimary
        case .red: Color(red: 1, green: 0.4, blue: 0.38)
        case .green: Color(red: 0.4, green: 0.85, blue: 0.45)
        case .blue: Color(red: 0.42, green: 0.6, blue: 1)
        }
    }
}

/// Gives its view the whole width there is, and a height in proportion to
/// it, within limits: a graph that is as large as the panel allows and
/// neither flat in a narrow one nor taller than a wide one shows.
struct FullWidthLayout: Layout {
    /// The height for each point of width.
    let ratio: CGFloat
    let heights: ClosedRange<CGFloat>

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let offered = proposal.width ?? 320, width = offered.isFinite ? max(offered, 0) : 320
        return CGSize(width: width, height: (width * ratio).clamped(between: heights.lowerBound, and: heights.upperBound).rounded())
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}
