import CoreMedia
import SwiftUI
import UniformTypeIdentifiers

/// The clips of a row too narrow to press, drawn together. Zoomed out to a
/// whole episode, a layer shows hundreds of clips a point or two wide, and
/// as a `ClipBlockView` each has a menu, gestures, handles and
/// accessibility actions to keep up to date: a zoom step of 1,200 took a
/// second (code-review-notes.md, F205). A clip gets its own block once it
/// can be acted on: see `LayerClipRow.wholeClipIDs`.
struct ClipSlivers: View, Equatable {
    /// One clip, as its block would be drawn, without what a block this
    /// narrow leaves out.
    struct Sliver: Equatable {
        var clipID: UUID
        /// In the row's own coordinates.
        var x: CGFloat
        var width: CGFloat
        var tone: Color
        var isSelected = false
        var isEnabled = true
        /// Where it is tied to the music.
        var musicX: CGFloat?
    }

    let slivers: [Sliver]
    let height: CGFloat
    /// What the row does with the mouse here, as it is now; not compared.
    let actions: SliverActions

    nonisolated static func == (lhs: ClipSlivers, rhs: ClipSlivers) -> Bool {
        MainActor.assumeIsolated { lhs.slivers == rhs.slivers && lhs.height == rhs.height && lhs.actions === rhs.actions }
    }

    /// Slivers drawn alike, which are drawn at once.
    private struct Look: Hashable {
        var tone: Color
        var isSelected: Bool
        var isEnabled: Bool
    }

    /// The part of the row the slivers take, which the canvas covers:
    /// never much more than the view, however wide the timeline is.
    private var extent: (x: CGFloat, width: CGFloat) {
        let minX = slivers.map(\.x).min() ?? 0
        let maxX = slivers.map { $0.x + $0.width }.max() ?? 0
        return (minX, max(0, maxX - minX))
    }

    var body: some View {
        let extent = extent
        Canvas { context, _ in
            draw(in: context, from: extent.x)
        }
        .frame(width: extent.width, height: height)
        .overlay { SliverRenderProgress(slivers: slivers, origin: extent.x, height: height) }
        // Only the clips take the mouse, the gaps between them being the
        // track's.
        .contentShape(SliverHitShape(spans: slivers.map { ($0.x - extent.x, $0.width) }))
        // The pointer over a clip gives it its block, which takes the
        // press. A click that comes before that, as after a zoom with the
        // pointer still, is taken here.
        .simultaneousGesture(SpatialTapGesture().onEnded { [actions] in actions.onClick($0.location.x + extent.x) })
        .onDrop(of: [.url], delegate: SliverDropDelegate { [actions] in actions.onDropHover($0 + extent.x) })
        .offset(x: extent.x)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(slivers.count) narrow clips")
        .accessibilityHint("Zoom in to reach each of them")
    }

    private func draw(in context: GraphicsContext, from origin: CGFloat) {
        for (look, alike) in Dictionary(grouping: slivers, by: { Look(tone: $0.tone, isSelected: $0.isSelected, isEnabled: $0.isEnabled) }) {
            var fill = Path(), rim = Path()
            let line: CGFloat = look.isSelected ? 1.5 : 1
            for sliver in alike {
                let rect = CGRect(x: sliver.x - origin, y: 0, width: sliver.width, height: height)
                fill.addPath(Self.shape(rect))
                rim.addPath(Self.shape(rect.insetBy(dx: min(line, rect.width) / 2, dy: line / 2)))
            }
            let tone = look.isEnabled ? look.tone : look.tone.greyed()
            var context = context
            context.opacity = look.isEnabled ? 1 : 0.45
            context.fill(fill, with: .style(Design.clipFill(look.tone, selected: look.isSelected, enabled: look.isEnabled)))
            context.stroke(rim, with: .color(look.isSelected ? Design.textOnColor.opacity(0.95) : tone.opacity(0.85)), lineWidth: line)
            context.stroke(rim, with: .style(Design.bevelEdgeStrong), lineWidth: 1)
        }
        // The music points' lines and dots, as `MusicLinkMark` draws them.
        var lines = Path(), dots = Path(), dotRims = Path()
        for x in slivers.compactMap(\.musicX) {
            lines.addRect(CGRect(x: x - origin - 0.5, y: 0, width: 1, height: height))
            let dot = CGRect(x: x - origin - 3, y: height - 7, width: 6, height: 6)
            dots.addEllipse(in: dot)
            dotRims.addEllipse(in: dot.insetBy(dx: 0.5, dy: 0.5))
        }
        guard !lines.isEmpty else { return }
        context.fill(lines, with: .color(Design.musicLink.opacity(0.75)))
        context.fill(dots, with: .color(Design.musicLink))
        context.stroke(dotRims, with: .color(.black.opacity(0.55)), lineWidth: 1)
    }

    /// Where each of `slivers` still to be rendered has its progress bar,
    /// and how much of each is done, as a block's `RenderProgressBar`.
    nonisolated static func progressBars(
        _ slivers: [Sliver], height: CGFloat, progress: (UUID) -> Double?
    ) -> (pending: [CGRect], done: [CGRect]) {
        var pending: [CGRect] = [], done: [CGRect] = []
        for sliver in slivers {
            guard let progress = progress(sliver.clipID) else { continue }
            let bar = CGRect(x: sliver.x, y: height - 3, width: sliver.width, height: 3)
            pending.append(bar)
            if progress > 0 { done.append(CGRect(origin: bar.origin, size: CGSize(width: bar.width * min(progress, 1), height: 3))) }
        }
        return (pending, done)
    }

    private static func shape(_ rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(Design.Radius.chip, rect.width / 2), style: .continuous)
    }
}

/// The slivers' render progress bars: a view of its own, so that a render
/// going on redraws these and not the clips they sit on.
private struct SliverRenderProgress: View {
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?
    let slivers: [ClipSlivers.Sliver]
    let origin: CGFloat
    let height: CGFloat

    var body: some View {
        if let renderer {
            let bars = ClipSlivers.progressBars(slivers, height: height) { renderer.progressCell(forClip: $0).value }
            if !bars.pending.isEmpty {
                Canvas { context, _ in
                    context.translateBy(x: -origin, y: 0)
                    context.fill(Path { $0.addRects(bars.pending) }, with: .color(Design.statusPending))
                    context.fill(Path { $0.addRects(bars.done) }, with: .color(Design.statusDone))
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// Each sliver's place, widened as a block's is to take a press.
struct SliverHitShape: Shape {
    let spans: [(x: CGFloat, width: CGFloat)]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for span in spans {
            let width = max(span.width, ClipBlockView.minimumHitWidth)
            path.addRect(CGRect(x: span.x + span.width / 2 - width / 2, y: 0, width: width, height: rect.height))
        }
        return path
    }
}

/// What a row does with the mouse over its slivers, set each time the row
/// is drawn, and where the pointer is over the row: kept as a place in the
/// view, so the clip under it is known after a zoom or a scroll it didn't
/// move for. Not observed: the pointer moves far more often than the clip
/// under it changes.
@MainActor
final class SliverActions {
    /// Points across the row, in its own coordinates.
    var onClick: (CGFloat) -> Void = { _ in }
    var onDropHover: (CGFloat) -> Void = { _ in }
    var pointerViewX: CGFloat?
}

/// Hears a drag from the panels or the Finder over the slivers, so the
/// clip under it gets its block, which takes the drop.
struct SliverDropDelegate: DropDelegate {
    let onHover: (CGFloat) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.url]) }
    func dropEntered(info: DropInfo) { onHover(info.location.x) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        onHover(info.location.x)
        return DropProposal(operation: .cancel)
    }
    func performDrop(info: DropInfo) -> Bool { false }
}
