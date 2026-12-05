import SwiftUI

/// The ruled lines that hold the browser's tabs together, so clips,
/// timelines and generators sit on shelves and in cells rather than
/// floating on the well. They are grooves a little deeper than the track
/// area's layer separators (`Groove.Weight.rule`): engraved, since they
/// part one thing from the next. See docs/browser.md, "Rules".
extension View {
    /// A groove along the top or bottom edge, run out past the content by
    /// `bleed` on each side to reach the well's edges.
    func browserShelf(_ edge: VerticalEdge, bleed: CGFloat = 0) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            Groove(weight: .rule)
                .padding(.horizontal, -bleed)
        }
    }

    /// A groove down the leading edge, set back into the gap before it by
    /// `gap` / 2, so it parts this cell from the one before; none on a
    /// row's first cell (`shown` false).
    func browserCellRule(gap: CGFloat, shown: Bool = true) -> some View {
        overlay(alignment: .leading) {
            if shown {
                Groove(axis: .vertical, weight: .rule)
                    .offset(x: -(gap / 2) - 1)
            }
        }
    }
}
