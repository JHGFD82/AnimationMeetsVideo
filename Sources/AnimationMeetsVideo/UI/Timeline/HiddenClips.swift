import CoreMedia
import SwiftUI

/// The clips on an area's layers that are scrolled out of view past one end
/// of it, and which of them a place along that edge stands for. See
/// docs/timeline.md, "Clips out of view".
struct HiddenClips {
    /// A layer's row of clips as it is laid out in its area.
    struct Row {
        var layer: TimelineLayer
        var top: CGFloat
        var height: CGFloat
    }

    struct Item: Equatable {
        var layerID: UUID
        var clip: TimelineClip

        static func == (a: Item, b: Item) -> Bool { a.clip.id == b.clip.id && a.layerID == b.layerID }
    }

    /// The layers out of view, the nearest to the edge first.
    let layers: [TimelineLayer]

    init(_ rows: [Row], past end: LayerEnd, of window: AreaWindow) {
        let hidden = rows.filter { window.end(hiding: $0.top, height: $0.height) == end }.map(\.layer)
        layers = end == .top ? hidden.reversed() : hidden
    }

    /// Their clips that play any of `range`, in seconds, the nearest
    /// layer's first.
    func items(in range: ClosedRange<Double>) -> [Item] {
        layers.flatMap { layer in
            layer.clips.lazy
                .filter { $0.startOffset.seconds < range.upperBound && $0.endOffset.seconds > range.lowerBound }
                .map { Item(layerID: layer.id, clip: $0) }
        }
    }

    /// The clip playing at `seconds` on the nearest layer with one there.
    func item(at seconds: Double) -> Item? {
        for layer in layers {
            if let clip = layer.clips.first(where: { $0.startOffset.seconds <= seconds && seconds < $0.endOffset.seconds }) {
                return Item(layerID: layer.id, clip: clip)
            }
        }
        return nil
    }
}

/// What shows of each area's layers, kept up as they scroll. Apart from the
/// timeline's state, so that scrolling redraws only what reads it.
@MainActor
@Observable
final class AreaWindows {
    private(set) var shown: [LayerKind: AreaWindow] = [:]

    func show(_ window: AreaWindow, of kind: LayerKind) {
        if shown[kind] != window { shown[kind] = window }
    }
}

/// Thin bars along the top or bottom edge of an area's tracks, where clips
/// on layers scrolled out of view past it play. Click one to go to its clip.
struct HiddenClipsEdge: View {
    let kind: LayerKind
    let end: LayerEnd
    let rows: [HiddenClips.Row]
    let windows: AreaWindows
    let viewport: TimelineViewport
    let name: (UUID) -> String
    let onShow: (HiddenClips.Item) -> Void

    @State private var hovered: HiddenClips.Item?

    static let barHeight: CGFloat = 4
    /// How far from the edge a bar takes clicks.
    static let hitHeight: CGFloat = 8
    /// The narrowest a bar is drawn, however short its clip.
    private static let leastWidth: CGFloat = 3
    /// How many clips VoiceOver is offered by name.
    private static let mostActions = 10

    var body: some View {
        if let window = windows.shown[kind] {
            let seconds = viewport.seconds(atX: 0)...viewport.seconds(atX: viewport.width)
            let items = HiddenClips(rows, past: end, of: window).items(in: seconds)
            if !items.isEmpty { bars(items) }
        }
    }

    private func bars(_ items: [HiddenClips.Item]) -> some View {
        let edge: Alignment = end == .top ? .topLeading : .bottomLeading
        return Canvas { context, size in
            let y = end == .top ? 0 : size.height - Self.barHeight
            // The nearest layer's last, over the others'.
            for item in items.reversed() {
                let span = span(of: item)
                let bar = Path(CGRect(x: span.lowerBound, y: y, width: span.upperBound - span.lowerBound, height: Self.barHeight))
                context.fill(bar, with: .color(item == hovered ? .white : Design.textSecondary))
                context.stroke(bar, with: .color(.black.opacity(0.7)), lineWidth: 1)
            }
        }
        .frame(width: viewport.width, height: Self.hitHeight)
        .overlay(alignment: edge) {
            // A view of its own for each clip, so each has its own tooltip.
            if let hovered, items.contains(hovered) {
                let span = span(of: hovered)
                Color.clear
                    .frame(width: span.upperBound - span.lowerBound, height: Self.hitHeight)
                    .contentShape(Rectangle())
                    .help("\(name(hovered.clip.id)), on a layer out of view \(place). Click to go to it.")
                    .offset(x: span.lowerBound)
                    .id(hovered.clip.id)
            }
        }
        // Between the bars, what is under them keeps its clicks.
        .contentShape(HitShape(spans: items.map(span)))
        .onContinuousHover { phase in
            let under: HiddenClips.Item? = if case .active(let point) = phase { item(atX: point.x, among: items) } else { nil }
            if under != hovered { hovered = under }
        }
        .onTapGesture { point in
            if let item = item(atX: point.x, among: items) { onShow(item) }
        }
        .accessibilityElement()
        .accessibilityLabel("\(kind.name) clips out of view \(place)")
        .accessibilityValue(items.count == 1 ? "1 clip" : "\(items.count) clips")
        .accessibilityHint("Actions go to each")
        .accessibilityActions {
            ForEach(items.prefix(Self.mostActions), id: \.clip.id) { item in
                Button("Go to \(name(item.clip.id))") { onShow(item) }
            }
        }
    }

    private var place: String { end == .top ? "above" : "below" }

    /// Where a clip's bar is, within the tracks.
    private func span(of item: HiddenClips.Item) -> ClosedRange<CGFloat> {
        let from = viewport.x(atSeconds: item.clip.startOffset.seconds).clamped(between: 0, and: viewport.width - Self.leastWidth)
        let to = viewport.x(atSeconds: item.clip.endOffset.seconds).clamped(between: 0, and: viewport.width)
        return from...max(to, from + Self.leastWidth)
    }

    /// The clip whose bar is on top at `x`.
    private func item(atX x: CGFloat, among items: [HiddenClips.Item]) -> HiddenClips.Item? {
        items.first { span(of: $0).contains(x) }
    }

    private struct HitShape: Shape {
        let spans: [ClosedRange<CGFloat>]

        func path(in rect: CGRect) -> Path {
            Path { path in
                for span in spans {
                    path.addRect(CGRect(x: span.lowerBound, y: rect.minY, width: span.upperBound - span.lowerBound, height: rect.height))
                }
            }
        }
    }
}

extension TimelineView {
    /// The bars along `end` of an area, over its tracks.
    func hiddenClipsEdge(_ kind: LayerKind, _ end: LayerEnd, blocks: [LayerBlock], viewport: TimelineViewport, labelColumnWidth: CGFloat) -> some View {
        HiddenClipsEdge(
            kind: kind, end: end, rows: Self.rows(blocks), windows: areaWindows, viewport: viewport,
            name: { project.clipName($0, in: timelineID) }, onShow: { goTo($0) }
        )
        .padding(.leading, labelColumnWidth)
    }

    private static func rows(_ blocks: [LayerBlock]) -> [HiddenClips.Row] {
        blocks.map { HiddenClips.Row(layer: $0.layer, top: $0.top, height: $0.clipRowHeight) }
    }

    /// Selects a clip out of view, scrolls its area to it and lights it up.
    private func goTo(_ item: HiddenClips.Item) {
        host.dispatch(.selectClip(layer: item.layerID, clip: item.clip))
        shownFocus.light(TimelineClipFocus(timelineID: timelineID, layerID: item.layerID, clipID: item.clip.id))
    }

    /// Goes to the nearest clip at the playhead that is out of view past
    /// `end` of its area, in the first area with one: the bars' clicks,
    /// from the menu. False with none.
    func goToHiddenClip(past end: LayerEnd) -> Bool {
        let seconds = playheadTime.seconds
        for kind in shownAreaLayout.shown {
            guard let window = areaWindow(kind),
                  let item = HiddenClips(Self.rows(blocks(for: kind)), past: end, of: window).item(at: seconds)
            else { continue }
            goTo(item)
            return true
        }
        return false
    }
}
