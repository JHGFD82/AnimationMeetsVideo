import SwiftUI

/// A scene's number, in a faded tab in the top left corner of its
/// thumbnail: the word "Scene" said nothing the heading over the scenes
/// didn't, and took a line. The tab is rounded where it meets the
/// thumbnail's corner and cut off on a slant at its own, a slate's corner
/// rather than another rounded chip. A scene whose start was set by hand
/// shows a hand beside its number. The number is the same size as the
/// duration in the opposite corner.
struct SceneBadge: View {
    let number: Int
    let setByHand: Bool
    let isSelected: Bool

    /// How far the slanted corner cuts in.
    static let cut: CGFloat = 5

    var body: some View {
        HStack(spacing: 2) {
            Text("\(number)")
                .font(Design.Typeface.numericTag)
            if setByHand {
                Image(systemName: "hand.point.up.left")
                    .font(Design.Typeface.glyphTiny)
                    .help("Boundary set by hand")
            }
        }
        .foregroundStyle(Design.textOnColor.opacity(0.9))
        .padding(.leading, 4)
        .padding(.trailing, 3 + Self.cut / 2)
        .padding(.vertical, 1)
        .background(
            SlateTab(radius: Design.Radius.chip, cut: Self.cut)
                .fill(isSelected ? Design.accent.opacity(0.85) : Color.black.opacity(0.5))
        )
    }
}

/// A tab rounded at its top left and cut on a slant at its bottom right.
struct SlateTab: Shape {
    var radius: CGFloat
    var cut: CGFloat

    func path(in rect: CGRect) -> Path {
        let cut = min(cut, rect.height, rect.width)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(
            center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius,
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
