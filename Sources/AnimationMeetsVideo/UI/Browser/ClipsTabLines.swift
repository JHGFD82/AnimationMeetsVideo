import SwiftUI

/// The Assets tab's lines, each where `ClipsTabLayout` has it, drawing only
/// those in and near the view. A file's name stays at the top while any of
/// what is under it shows, until the next one pushes it off.
///
/// A view of its own, so scrolling draws only it again and not the tab.
struct ClipsTabLines<Row: View>: View {
    let lines: [ClipsTabModel.Line]
    /// The room across, which notes wrap to.
    let width: CGFloat
    let viewHeight: CGFloat
    let place: ClipsTabPlace
    let row: (ClipsTabModel.Line, ClipsTabModel.Rule?) -> Row

    var body: some View {
        let layout = place.layOut(lines, width: width)
        let top = place.window.top
        let drawn = layout.drawn(from: top, to: top + viewHeight + ClipsTabWindow.step * 3)
        ZStack(alignment: .topLeading) {
            ForEach(drawn.map { Drawn(place: $0, line: layout.lines[$0]) }) { drawn in
                let line = drawn.line, kind = layout.kinds[drawn.place]
                row(line, layout.rules[line.id])
                    // As tall as it is, and not as the list.
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { place.measured(line.id, kind, height: $0) }
                    .modifier(PinnedLabel(travel: line.isLabel ? layout.travel(ofLabelAt: drawn.place) : nil))
                    .offset(y: layout.tops[drawn.place])
                    // Over what scrolls under it.
                    .zIndex(line.isLabel ? 1 : 0)
                    .onAppear { place.shown.insert(line.id) }
                    .onDisappear { place.shown.remove(line.id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: layout.height, alignment: .topLeading)
        .onChange(of: place.window.revision) { _, _ in place.keepInView(viewHeight: viewHeight) }
    }

    private struct Drawn: Identifiable {
        let place: Int
        let line: ClipsTabModel.Line
        var id: ClipsTabModel.LineID { line.id }
    }
}

/// Which stretch of the Assets tab's list is drawn. Scrolling changes it a
/// step at a time, so the lines are drawn again only every so often.
@MainActor @Observable
final class ClipsTabWindow {
    /// How far the list scrolls before more is drawn, and how far beyond the
    /// view lines are, for it to have them by then.
    nonisolated static let step: CGFloat = 160

    /// Where the lines drawn begin: a step or two above the view.
    private(set) var top: CGFloat = -step
    /// Goes up when lines drawn turn out another height than they were
    /// taken to be.
    fileprivate(set) var revision = 0

    /// The step a list scrolled to `offset` is at.
    nonisolated static func stepped(_ offset: CGFloat) -> CGFloat { (offset / step).rounded(.down) * step }

    func scrolled(toStep offset: CGFloat) {
        let top = offset - Self.step
        if self.top != top { self.top = top }
    }

    func heightsChanged() { revision += 1 }
}

/// Keeps a file's name at the top of the view while `travel` lets it go down
/// its section, covering what scrolls under it; in its place among the
/// lines, it is drawn as any of them. Nil for a line that isn't a name.
private struct PinnedLabel: ViewModifier {
    let travel: CGFloat?
    @State private var isKept = false

    func body(content: Content) -> some View {
        if let travel {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if isKept {
                        Design.Surface.raised.color
                            .browserShelf(.bottom)
                            .padding(.horizontal, -ClipsTab.sidePadding)
                    }
                }
                // As it is laid out with the scrolling, not a redraw later,
                // or it would shake.
                .visualEffect { content, proxy in
                    content.offset(y: min(max(0, -proxy.frame(in: .scrollView).minY), travel))
                }
                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < -0.5 } action: { isKept = $0 }
        } else {
            content
        }
    }
}
