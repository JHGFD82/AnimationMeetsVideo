import CoreMedia
import Observation
import SwiftUI

/// How the effects panel lays out its control column and the lanes beside
/// it: the column is as wide as its widest row needs (so a large value
/// never runs into the lanes), and the lanes take the rest, which they can
/// be zoomed and scrolled across, past either end of which they bounce, as
/// the timeline's do.
///
/// It is a class the lanes read as they draw (`LaneWindow`), so a scroll
/// redraws only them, not the rows' controls, which are kept between
/// redraws (`StackRow`).
///
/// It zooms and scrolls as a `SecondsViewport`, in the lanes' points at
/// the whole clip's zoom, which stand for the clip's time: the lanes span
/// `0...viewWidth` of them, and a zoom of 2 shows a point of the window
/// for every half of one.
@MainActor @Observable
final class LaneViewport: SecondsViewport {
    /// The control column's width: at least `leastLabelWidth`, and the
    /// widest it has needed since the clip was selected, so it doesn't
    /// resize back as a value shortens.
    var labelWidth: CGFloat
    private let leastLabelWidth: CGFloat
    private let isInDesigner: Bool
    /// The room either side of the lanes' window: in a designer enough for
    /// the clips and beats next to the clip to show in its timeline, less
    /// in one whose settings have only part of the card.
    var inset: CGFloat {
        guard isInDesigner else { return EffectsPanelMetrics.laneInset }
        return panelWidth > EffectsPanelMetrics.roomyWidth ? EffectsPanelMetrics.designerLaneInset : EffectsPanelMetrics.designerLaneInset / 2
    }
    /// The panel's own width, which the rows are wider than when it has no
    /// room for the least their lanes are given; 0 until it is known.
    var panelWidth: CGFloat = 0
    /// Where the stack's scroll view is, in window coordinates.
    @ObservationIgnored var stackFrame: CGRect = .zero
    /// Where the lanes' window is across, in window coordinates.
    var column: ClosedRange<CGFloat> {
        let start = stackFrame.minX + labelWidth + inset
        return start...max(start, stackFrame.maxX - inset)
    }
    /// The width of the lanes' window, and of the lanes themselves when
    /// not zoomed in.
    private(set) var viewWidth: CGFloat = 0
    /// Of `viewWidth`, what the clip has and what a frame of it is wide;
    /// the rest is the frame after the clip.
    private(set) var clipWidth: CGFloat = 0
    private var frameWidth: CGFloat = 0
    /// The left edge and the zoom, in the lanes' points at the whole
    /// clip's zoom.
    var visibleStart: Double = 0
    var secondsPerPoint: Double = 1
    /// The closest zoom: one frame `TimelineViewport.maximumFrameWidth` wide.
    private(set) var maxZoom: CGFloat = 1
    /// What a zoom past either limit stretches, and a scroll past either
    /// end slides.
    var zoomBand = RubberBandZoom()
    var scrollBand = RubberBandScroll()
    /// The rows that go across the lanes, a tone graph among them: where
    /// each is down the stack, for the playhead's line to stop at.
    private(set) var wideRows: [UUID: ClosedRange<CGFloat>] = [:]
    /// The same in the window, for a press on one not to begin a lasso.
    @ObservationIgnored private var wideFrames: [UUID: CGRect] = [:]

    init(leastLabelWidth: CGFloat = EffectsPanelMetrics.labelWidth, isInDesigner: Bool = false) {
        self.leastLabelWidth = leastLabelWidth
        self.isInDesigner = isInDesigner
        labelWidth = leastLabelWidth
    }

    func place(wideRow id: UUID, down stack: ClosedRange<CGFloat>, in window: CGRect) {
        if wideRows[id] != stack { wideRows[id] = stack }
        wideFrames[id] = window
    }

    func remove(wideRow id: UUID) {
        if wideRows[id] != nil { wideRows[id] = nil }
        wideFrames[id] = nil
    }

    func isOnWideRow(_ point: CGPoint) -> Bool { wideFrames.values.contains { $0.contains(point) } }

    /// The frame after the clip stays as wide on screen until a true frame
    /// is wider (`ClipLaneGeometry.nextFrameWidth`), so in unzoomed points
    /// it narrows as the lanes zoom in.
    var viewBounds: (start: Double, end: Double) {
        (0, Double(clipWidth + max(frameWidth, (viewWidth - clipWidth) / zoom)))
    }
    var closestZoom: Double { 1 / Double(maxZoom) }
    var farthestZoom: Double { 1 }
    var zoomFocus: Double { seconds(atX: viewWidth / 2) }

    /// How many times wider than the window the lanes are: 1 shows the
    /// whole clip.
    var zoom: CGFloat { CGFloat(1 / secondsPerPoint) }
    /// How far the lanes are scrolled, within `0...maxScrollX`.
    var scrollX: CGFloat { CGFloat(visibleStart / secondsPerPoint) }
    var maxScrollX: CGFloat { max(0, CGFloat(viewBounds.end) * zoom - viewWidth) }
    /// How far a mark round the clip's rows stops short of their right
    /// edge, to leave out the frame after the clip; none while the clip's
    /// end is scrolled out of view.
    var pastClipWidth: CGFloat {
        max(0, viewWidth + inset - (clipWidth * zoom - scrollX))
    }

    /// Takes the window's width and the closest zoom, as the panel is
    /// resized or the clip changes. The zoom and the scroll, in points,
    /// stay as they were as far as they still fit. `clipWidth` is the
    /// clip's share of the width, all of it when nil, and `frameWidth` a
    /// frame's.
    func fit(width: CGFloat, clipWidth: CGFloat? = nil, frameWidth: CGFloat = 0, maxZoom: CGFloat) {
        let scroll = scrollX
        viewWidth = width
        self.clipWidth = clipWidth ?? width
        self.frameWidth = frameWidth
        self.maxZoom = max(1, maxZoom)
        secondsPerPoint = max(secondsPerPoint, closestZoom)
        visibleStart = Double(scroll) * secondsPerPoint
        clampView()
    }

    /// Shows the whole clip again, for another clip or effect.
    func reset() {
        labelWidth = leastLabelWidth
        showWholeClip()
        zoomBand = RubberBandZoom()
        scrollBand = RubberBandScroll()
    }

    func showWholeClip() {
        secondsPerPoint = 1
        visibleStart = 0
    }

    /// A step of zoom or scroll for VoiceOver and the keyboard, which
    /// can't pinch or swipe.
    func zoomStep(in zoomingIn: Bool) {
        zoomingIn ? zoomIn() : zoomOut()
    }

    func scrollStep(later: Bool) {
        scroll(byPoints: (later ? 1 : -1) * viewWidth / 2)
    }
}

/// The width the widest row's controls need, which `LaneViewport` gives
/// the control column.
struct ControlColumnWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// Has the control column grow to the width this row's controls need if
    /// nothing limited them, so a large value never runs into the lanes
    /// beside it. `controls` are laid out a second time to measure them,
    /// out of sight and out of reach: also of Tab, which otherwise went
    /// from an open value to the second one of itself.
    func widensControlColumn(_ controls: () -> some View) -> some View {
        background(alignment: .leading) {
            controls()
                .fixedSize(horizontal: true, vertical: false)
                .hidden()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .environment(\.numericFieldTabOrder, nil)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ControlColumnWidthKey.self, value: proxy.size.width)
                })
        }
    }
}

/// A lane (or the ruler, or the playhead's line) in its window of the
/// zoomed and scrolled lanes. What it holds is laid out at the zoomed
/// width, in the lanes' own coordinates, so what it does with a point
/// doesn't change with the scroll.
struct LaneWindow<Content: View>: View {
    @Environment(LaneViewport.self) private var viewport
    @ViewBuilder let content: () -> Content

    var body: some View {
        let width = viewport.viewWidth
        content()
            .offset(x: -viewport.scrollX)
            .frame(width: width, alignment: .leading)
            .clipped()
            .rubberBandStretch(viewport.zoomBand)
            .rubberBandScroll(viewport.scrollBand, length: width)
            .frame(width: width, alignment: .leading)
            .clipped()
    }
}

/// A row that goes across the lanes too, as wide as the panel (not the
/// rows, which a narrow one cuts off), over a background of its own.
struct AcrossLanes: ViewModifier {
    let id: UUID
    @Environment(LaneViewport.self) private var viewport

    private struct Place: Equatable {
        var stack: CGRect
        var window: CGRect
    }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: viewport.panelWidth > 0 ? viewport.panelWidth : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Design.Surface.sunken.color)
            .onGeometryChange(for: Place.self) { proxy in
                Place(stack: proxy.frame(in: .named(EffectStackLayout.space)), window: proxy.frame(in: .global))
            } action: { place in
                viewport.place(wideRow: id, down: place.stack.minY...max(place.stack.minY, place.stack.maxY), in: place.window)
            }
            .onDisappear { viewport.remove(wideRow: id) }
    }
}

/// Leaves out the parts of what is over the lanes that wide rows are in.
struct BesideWideRows: ViewModifier {
    @Environment(LaneViewport.self) private var viewport

    func body(content: Content) -> some View {
        content.clipShape(Gaps(rows: viewport.wideRows.values.sorted { $0.lowerBound < $1.lowerBound }))
    }

    /// Everything but `rows`, down the stack.
    struct Gaps: Shape {
        let rows: [ClosedRange<CGFloat>]

        func path(in rect: CGRect) -> Path {
            // Whatever is drawn past the sides stays.
            let all = rect.insetBy(dx: -40, dy: 0)
            return Path { path in
                var top = all.minY
                for row in rows where row.upperBound > top {
                    if row.lowerBound > top { path.addRect(CGRect(x: all.minX, y: top, width: all.width, height: min(row.lowerBound, all.maxY) - top)) }
                    top = row.upperBound
                }
                if top < all.maxY { path.addRect(CGRect(x: all.minX, y: top, width: all.width, height: all.maxY - top)) }
            }
        }
    }
}

/// `selectedRow` for rows with lanes: the mark ends at the clip's end, so
/// the frame after it, which the effect doesn't change, is left out, but
/// not round a row that goes across the lanes, which it would run over. It
/// reads the scroll itself, so the rows aren't redrawn by one.
struct SelectedLaneRow: ViewModifier {
    let isSelected: Bool
    let showsLanes: Bool
    var goesAcross = false
    @Environment(LaneViewport.self) private var viewport

    func body(content: Content) -> some View {
        content.selectedRow(isSelected, trailingInset: isSelected && showsLanes && !goesAcross ? viewport.pastClipWidth : 0)
    }
}

/// A row's controls, in the control column.
struct ControlColumn<Content: View>: View {
    @Environment(LaneViewport.self) private var viewport
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().frame(width: viewport.labelWidth, alignment: .leading)
    }
}
