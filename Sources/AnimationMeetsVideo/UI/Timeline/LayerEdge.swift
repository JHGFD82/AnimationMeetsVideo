import SwiftUI

/// The outer edge of an area's layers while something is held past it: it
/// stretches against the pull, and past half a row gives way to the place
/// of a new layer.
struct LayerEdgePull: Equatable {
    var place: NewLayerPlace
    /// How far the edge is drawn out while it holds.
    var stretch: CGFloat
    /// Whether it gave way: a drop now makes the layer.
    var isOpen: Bool
    /// The room there is in the area below its layers, for the bottom edge:
    /// where that is less than the edge needs, the layers move up.
    var room: CGFloat = .infinity

    /// The most an edge that holds is drawn out.
    static let reach: CGFloat = 12

    /// The pull of a pointer `distance` past the edge, which gives way
    /// after `give`, or never where a new layer would gain nothing.
    init(place: NewLayerPlace, distance: CGFloat, give: CGFloat, room: CGFloat = .infinity, givesWay: Bool) {
        self.place = place
        self.room = room
        isOpen = givesWay && distance >= give
        // Open, it is the same wherever the pointer goes on to.
        stretch = isOpen ? Self.reach : Self.reach * (1 - exp(-max(0, distance) / Self.reach))
    }

    /// An edge open for media held over it, which has no layer to stay on.
    init(open place: NewLayerPlace) {
        self.place = place
        stretch = Self.reach
        isOpen = true
    }

    /// How far up the layers move for the edge, or the row it opens to
    /// (`rowHeight` tall), to show below them.
    func lift(rowHeight: CGFloat) -> CGFloat {
        place.end == .bottom ? max(0, (isOpen ? rowHeight : stretch) - max(0, room)) : 0
    }

    /// The stretch as a move down the screen.
    var offset: CGFloat { place.end == .top ? -stretch : stretch }
}

/// Where an area's layers lie in the window, for telling how far past them
/// a pointer is.
struct LayerEdges: Equatable {
    var kind: LayerKind
    /// The visible part of the area.
    var area: CGRect
    /// Its layers together, scrolled as they are: of no height with none.
    var layers: CGRect
    /// How far up they have moved from there for an edge being pulled
    /// (`LayerEdgePull.lift`).
    var lifted: CGFloat = 0
    /// How far above the area still counts as above its layers: its title
    /// bar, and for the first area the ruler over it.
    var roomAbove: CGFloat
    /// The height a layer made here gets.
    var rowHeight: CGFloat

    /// Where the layers end when nothing pulls them.
    private var restingEnd: CGFloat { layers.maxY + lifted }
    /// The room below them then.
    var room: CGFloat { area.maxY - restingEnd }

    /// Which edge a pointer is past and how far, and how far it goes before
    /// that gives way; nil for one that isn't past any. An area with no
    /// layers is past its edge anywhere. `roomBelow` is how far below the
    /// area still counts as below its layers: with an area as tall as its
    /// layers there is nowhere else to be.
    func passed(by pointer: CGPoint, roomBelow: CGFloat = 0) -> (end: LayerEnd, distance: CGFloat, give: CGFloat)? {
        guard pointer.x >= area.minX, pointer.x <= area.maxX else { return nil }
        if pointer.y < area.minY {
            // Scrolled down, the first layer's edge isn't there to pull. As
            // it springs shut it is a little above for a moment.
            guard layers.height > 0, pointer.y >= area.minY - roomAbove, layers.minY >= area.minY - LayerEdgePull.reach / 2 else { return nil }
            return (.top, area.minY - pointer.y, AreaTitleBar.height / 2)
        }
        guard pointer.y < area.maxY + roomBelow, pointer.y >= restingEnd else { return nil }
        guard layers.height > 0 else { return (.bottom, pointer.y - restingEnd, 0) }
        // Half a row, or half of what room there is below the layers.
        let give = min(24, rowHeight / 2, room / 2)
        return (.bottom, pointer.y - restingEnd, max(8, give))
    }

    /// How far down from `row`, on a layer of `rowKind`, the row of a layer
    /// made at `end` is.
    func newRowOffset(at end: LayerEnd, from row: CGRect, in rowKind: LayerKind) -> CGFloat {
        switch end {
        // The layers of the area it is in move up with it, if they do.
        case .bottom where rowKind == kind: layers.maxY - row.minY
        case .bottom: restingEnd - max(0, rowHeight - max(0, room)) - row.minY
        // The layers part to make room, and those of the area it is in
        // move down with it.
        case .top where rowKind == kind: layers.minY - row.minY - rowHeight
        case .top: area.minY - row.minY
        }
    }
}

/// The edge being pulled, kept out of `TimelineView`'s own state so only
/// the edges follow it, on every move of a drag.
@MainActor
@Observable
final class LayerEdgeModel {
    private(set) var pull: LayerEdgePull?
    /// How the last change moves the layers and the edge: held, the edge is
    /// under the pointer and moves with it, and is gone at once when its
    /// layer was made; let go it bounces.
    private(set) var motion: Motion = .follows

    enum Motion {
        case follows, opens, springsShut

        @MainActor
        var animation: Animation? {
            switch self {
            case .follows: nil
            case .opens: Design.Motion.respecting(Design.Motion.glide)
            case .springsShut: Design.Motion.respecting(Design.Motion.springBack)
            }
        }
    }

    func show(_ next: LayerEdgePull?) {
        guard next != pull else { return }
        motion = next == nil ? .springsShut : next?.isOpen != pull?.isOpen && (next?.isOpen == true || pull != nil) ? .opens : .follows
        pull = next
    }

    /// The layer was made: its row is where the edge was open.
    func layerWasMade() {
        motion = .follows
        pull = nil
    }

    /// How far the layers of an area have parted from its top.
    func parting(of kind: LayerKind, rowHeight: CGFloat) -> CGFloat {
        guard let pull, pull.place == NewLayerPlace(kind: kind) else { return 0 }
        return pull.isOpen ? rowHeight : pull.stretch
    }

    /// How far the layers of an area have moved up from its bottom.
    func lift(of kind: LayerKind, rowHeight: CGFloat) -> CGFloat {
        guard let pull, pull.place.kind == kind else { return 0 }
        return pull.lift(rowHeight: rowHeight)
    }
}

extension View {
    /// Moves an area's layers down from its top as the edge there is
    /// pulled, to make room for a new one, whose place shows behind them,
    /// or up from its bottom where there is no room below them.
    func partedByLayerEdge(_ model: LayerEdgeModel, kind: LayerKind, height: CGFloat, labelColumnWidth: CGFloat) -> some View {
        modifier(LayersParting(model: model, kind: kind, height: height, labelColumnWidth: labelColumnWidth))
    }
}

private struct LayersParting: ViewModifier {
    let model: LayerEdgeModel
    let kind: LayerKind
    let height: CGFloat
    let labelColumnWidth: CGFloat

    func body(content: Content) -> some View {
        let parting = model.parting(of: kind, rowHeight: height) - model.lift(of: kind, rowHeight: height)
        content
            .offset(y: parting)
            .animation(model.motion.animation, value: parting)
            .background(alignment: .topLeading) {
                LayerEdgeRow(model: model, place: NewLayerPlace(kind: kind), height: height, labelColumnWidth: labelColumnWidth)
            }
    }
}

/// The place past one edge of an area's layers, drawn while it is pulled:
/// a band growing out of the edge, and once it gives way an outline saying
/// what a drop there makes. Lies behind the layers.
struct LayerEdgeRow: View {
    let model: LayerEdgeModel
    let place: NewLayerPlace
    /// How tall it is open.
    let height: CGFloat
    let labelColumnWidth: CGFloat

    var body: some View {
        let pull = model.pull.flatMap { $0.place == place ? $0 : nil }
        let isOpen = pull?.isOpen == true
        LayerEdgeBand(
            extent: pull.map { $0.isOpen ? height : min($0.stretch, height) } ?? 0,
            isOpen: isOpen, tone: place.kind.tone, springs: model.motion != .follows
        )
        .overlay(alignment: .leading) {
            Label("New \(place.kind.name) Layer", systemImage: "plus.rectangle.on.rectangle")
                .font(Design.Typeface.label.weight(.semibold))
                .foregroundStyle(Design.textPrimary)
                .lineLimit(1)
                .padding(.leading, Design.Space.step)
                .frame(width: labelColumnWidth, alignment: .leading)
                .opacity(isOpen ? 1 : 0)
        }
        .frame(height: height)
        .decorative()
    }
}

/// The band an edge is drawn out into, down from the top of the view, and
/// the bright edge itself. Core Animation, not SwiftUI state, so letting go
/// bounces it without laying out the timeline.
struct LayerEdgeBand: NSViewRepresentable {
    /// How far the edge is out.
    let extent: CGFloat
    /// Whether it is open as a new layer's place, outlined.
    let isOpen: Bool
    let tone: Color
    /// Whether it springs to where it is now, or is there at once.
    let springs: Bool

    func makeNSView(context: Context) -> BandView { BandView(frame: .zero) }

    func updateNSView(_ view: BandView, context: Context) {
        view.show(extent: extent, isOpen: isOpen, tone: NSColor(tone), springs: springs && !Design.Motion.isReduced)
    }

    final class BandView: NSView {
        static let springKey = "edge"
        private static let fadeKey = "fade"

        /// The bright line at the end of the band.
        let edge = CALayer()
        private let band = CALayer()
        private let outline = CAShapeLayer()
        private(set) var extent: CGFloat = 0
        private var isOpen = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = false
            // Grows down from the top.
            band.anchorPoint = .zero
            band.opacity = 0.16
            edge.opacity = 0
            outline.fillColor = nil
            outline.lineWidth = 1.5
            outline.lineDashPattern = [5, 3]
            outline.opacity = 0
            for sublayer in [band, outline, edge] { layer?.addSublayer(sublayer) }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        /// Top-left origin, as the SwiftUI layout around it.
        override var isFlipped: Bool { true }

        /// Drawn only: the drag it answers belongs to the clip, and drops
        /// to the area over it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            withoutActions { place() }
        }

        func show(extent next: CGFloat, isOpen opens: Bool, tone: NSColor, springs: Bool) {
            withoutActions {
                band.backgroundColor = tone.cgColor
                edge.backgroundColor = tone.cgColor
                outline.strokeColor = tone.cgColor
                guard next != extent || opens != isOpen else { return }
                let fromY = edge.presentation()?.position.y ?? edge.position.y
                let fromScale = (band.presentation()?.value(forKeyPath: "transform.scale.y") as? CGFloat) ?? scale
                extent = next
                isOpen = opens
                place()
                edge.opacity = next > 0 ? 1 : 0
                outline.opacity = opens ? 1 : 0
                edge.removeAnimation(forKey: Self.fadeKey)
                guard springs else {
                    for sublayer in [band, edge] { sublayer.removeAnimation(forKey: Self.springKey) }
                    return
                }
                // Shut, it bounces; open, it settles.
                let damping: CGFloat = next == 0 ? 13 : 28
                edge.add(Self.spring("position.y", from: fromY, to: edge.position.y, damping: damping), forKey: Self.springKey)
                let grow = Self.spring("transform.scale.y", from: fromScale, to: scale, damping: damping)
                band.add(grow, forKey: Self.springKey)
                if next == 0 {
                    // Seen until it has nearly come to rest.
                    let fade = CAKeyframeAnimation(keyPath: "opacity")
                    fade.values = [1, 1, 0]
                    fade.keyTimes = [0, 0.5, 1]
                    fade.duration = grow.duration
                    edge.add(fade, forKey: Self.fadeKey)
                }
            }
        }

        private var scale: CGFloat { bounds.height > 0 ? extent / bounds.height : 0 }

        private func place() {
            band.bounds = CGRect(origin: .zero, size: bounds.size)
            band.position = .zero
            band.setValue(scale, forKeyPath: "transform.scale.y")
            edge.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: 2)
            edge.position = CGPoint(x: bounds.midX, y: extent - 1)
            outline.frame = bounds
            outline.path = bounds.width > 8 && bounds.height > 8
                ? CGPath(roundedRect: bounds.insetBy(dx: 2, dy: 1.5), cornerWidth: 4, cornerHeight: 4, transform: nil) : nil
        }

        private func withoutActions(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }

        private static func spring(_ keyPath: String, from: CGFloat, to: CGFloat, damping: CGFloat) -> CASpringAnimation {
            let spring = CASpringAnimation(keyPath: keyPath)
            spring.fromValue = from
            spring.toValue = to
            spring.mass = 1
            spring.stiffness = 420
            spring.damping = damping
            spring.duration = spring.settlingDuration
            return spring
        }
    }
}

/// What the layers of an area lie on: the tracks' own surface as far as
/// the layers go, ending in a shadow on the deeper, empty space below.
struct LayersGround: View {
    let height: CGFloat
    /// Whether the area has a designer's backdrop, which shows through.
    var showsBackdrop = false

    var body: some View {
        (showsBackdrop ? Color.clear : Design.Surface.sunken.color)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: .bottom) {
                if height > 0 {
                    VStack(spacing: 0) {
                        Design.hairline.frame(height: 1)
                        LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 6)
                    }
                    .offset(y: 7)
                }
            }
            .decorative()
    }
}
