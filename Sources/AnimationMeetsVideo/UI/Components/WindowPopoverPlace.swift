import AppKit
import SwiftUI

/// Where the person has put an in-window popover, and how large: nothing
/// until it is moved or resized, while it stands beside what it points at.
/// Kept as text, for `@AppStorage`.
struct WindowPopoverPlace: RawRepresentable, Equatable {
    /// In the stage's coordinates.
    var frame: CGRect?

    init(_ frame: CGRect? = nil) { self.frame = frame }

    init?(rawValue: String) {
        guard !rawValue.isEmpty else { return }
        let parts = rawValue.split(separator: " ").compactMap { Double($0) }
        guard parts.count == 4, parts.allSatisfy(\.isFinite), parts[2] > 0, parts[3] > 0 else { return nil }
        frame = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
    }

    var rawValue: String {
        guard let frame else { return "" }
        return [frame.minX, frame.minY, frame.width, frame.height].map { "\(Double($0))" }.joined(separator: " ")
    }

    /// `frame` within `stage`, `margin` from its edges: moved in where it
    /// is past one, and smaller where there isn't the room.
    static func held(_ frame: CGRect, in stage: CGSize, margin: CGFloat) -> CGRect {
        let width = max(0, min(frame.width, stage.width - 2 * margin)), height = max(0, min(frame.height, stage.height - 2 * margin))
        return CGRect(
            x: frame.minX.clamped(between: margin, and: max(margin, stage.width - width - margin)),
            y: frame.minY.clamped(between: margin, and: max(margin, stage.height - height - margin)),
            width: width, height: height
        )
    }

    /// `frame` with the sides in `edges` moved by `change`, the others
    /// staying: no smaller than `least`, nor past `stage`'s margins.
    static func resized(
        _ frame: CGRect, edges: Edge.Set, by change: CGSize, least: CGSize, in stage: CGSize, margin: CGFloat
    ) -> CGRect {
        var left = frame.minX, right = frame.maxX, top = frame.minY, bottom = frame.maxY
        if edges.contains(.leading) { left = min(max(left + change.width, margin), right - least.width) }
        if edges.contains(.trailing) { right = max(min(right + change.width, stage.width - margin), left + least.width) }
        if edges.contains(.top) { top = min(max(top + change.height, margin), bottom - least.height) }
        if edges.contains(.bottom) { bottom = max(min(bottom + change.height, stage.height - margin), top + least.height) }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// The sides and corners of a popover, which resize it dragged. They reach
/// a little past it, so the scroll bars and the controls along its edges
/// stay clear of them.
struct WindowPopoverEdges: View {
    /// A side or corner dragged this far since the press.
    let onDrag: (Edge.Set, CGSize) -> Void
    let onEnded: () -> Void

    /// How far they reach outside the popover, and inside it.
    static let outside: CGFloat = 5
    private static let inside: CGFloat = 2
    private static let corner: CGFloat = 14

    private static let places: [(edges: Edge.Set, position: FrameResizePosition, alignment: Alignment)] = [
        (.top, .top, .top), (.bottom, .bottom, .bottom), (.leading, .leading, .leading), (.trailing, .trailing, .trailing),
        ([.top, .leading], .topLeading, .topLeading), ([.top, .trailing], .topTrailing, .topTrailing),
        ([.bottom, .leading], .bottomLeading, .bottomLeading), ([.bottom, .trailing], .bottomTrailing, .bottomTrailing),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.places.indices, id: \.self) { index in
                let place = Self.places[index]
                handle(place.edges)
                    .pointerStyle(.frameResize(position: place.position))
                    .gesture(
                        // The window's coordinates: the popover's own move
                        // with it.
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { onDrag(place.edges, $0.translation) }
                            .onEnded { _ in onEnded() }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place.alignment)
            }
        }
        .padding(-Self.outside)
        // The keyboard and VoiceOver resize it by the popover's own keys
        // and actions.
        .accessibilityHidden(true)
    }

    @ViewBuilder private func handle(_ edges: Edge.Set) -> some View {
        let thick = Self.outside + Self.inside
        let across = !edges.isDisjoint(with: .horizontal), along = !edges.isDisjoint(with: .vertical)
        if across, along {
            // An L round the corner, clear of what is in it.
            CornerShape(edges: edges, thickness: thick).fill(.clear).contentShape(CornerShape(edges: edges, thickness: thick))
                .frame(width: Self.corner, height: Self.corner)
        } else {
            Color.clear.contentShape(Rectangle())
                .frame(width: across ? thick : nil, height: along ? thick : nil)
                .padding(across ? .vertical : .horizontal, Self.corner)
        }
    }

    private struct CornerShape: Shape {
        let edges: Edge.Set
        let thickness: CGFloat

        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.addRect(CGRect(x: rect.minX, y: edges.contains(.top) ? rect.minY : rect.maxY - thickness, width: rect.width, height: thickness))
            path.addRect(CGRect(x: edges.contains(.leading) ? rect.minX : rect.maxX - thickness, y: rect.minY, width: thickness, height: rect.height))
            return path
        }
    }
}
