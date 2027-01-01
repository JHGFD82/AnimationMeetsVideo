import CoreGraphics
import CoreMedia
import Foundation

/// The box round the points picked together on a path (see
/// docs/shape-designer.md, "Points"): a corner dragged scales them about
/// the corner across from it, with Shift alike both ways and with Option
/// about their middle, and the handle over the top turns them about their middle, with Shift by 15°. The box
/// is upright in the frame, a little out from the points so that a press on
/// one of them is still that point's. Shown beside `PathHandles`, whose
/// points they are.
struct PathPointBoxHandles: ViewerHandleSet {
    let effectID: UUID

    enum Part: Equatable, Sendable {
        case corner(BoxPoint)
        case turn

        var handle: HandleID {
            switch self {
            case .corner(let point): .named("points:\(point.rawValue)")
            case .turn: .named("points:turn")
            }
        }

        init?(_ handle: HandleID?) {
            guard case .named(let name)? = handle, name.hasPrefix("points:") else { return nil }
            let part = name.dropFirst(7)
            if part == "turn" { self = .turn } else if let point = Int(part).flatMap(BoxPoint.init(rawValue:)), point.isCorner { self = .corner(point) } else { return nil }
        }
    }

    static let corners: [BoxPoint] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
    /// How far out from the points the box is, and the turning handle from
    /// the box, in view points.
    private static let margin = 12.0, lever = 18.0

    private struct Picked {
        var located: PathHandles.Located
        var points: Set<Int>
        /// Round the points, in the frame.
        var bounds: CGRect
        /// The box drawn.
        var box: CGRect
        var turn: CGPoint
    }

    private func picked(_ context: HandleContext) -> Picked? {
        guard !context.isLocked, let located = PathHandles.locate(effectID, context) else { return nil }
        let points = PathHandles.selected(context, in: located.path)
        guard points.count > 1, let bounds = Self.bounds(located, points) else { return nil }
        let margin = context.pixels(Self.margin), box = bounds.insetBy(dx: -margin, dy: -margin)
        return Picked(located: located, points: points, bounds: bounds, box: box, turn: CGPoint(x: box.midX, y: box.minY - context.pixels(Self.lever)))
    }

    private static func bounds(_ located: PathHandles.Located, _ points: Set<Int>) -> CGRect? {
        let places = points.map { located.frame(located.path.vertices[$0].point) }
        guard let x = places.map(\.x).min(), let y = places.map(\.y).min(), let right = places.map(\.x).max(), let bottom = places.map(\.y).max()
        else { return nil }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    func handles(_ context: HandleContext) -> [ViewerHandle] {
        guard let picked = picked(context) else { return [] }
        let refusal = PathHandles.driver(of: picked.located, in: context.clip), count = "\(picked.points.count) points"
        let corners = Self.corners.map { point in
            ViewerHandle(
                id: Part.corner(point).handle, place: point.point(in: picked.box), glyph: .square,
                cursor: refusal == nil ? .resize(angle: point == .topLeft || point == .bottomRight ? .pi / 4 : -.pi / 4) : .notAllowed,
                isEnabled: refusal == nil, refusal: refusal, name: "Scale Points, \(point.name)", value: count
            )
        }
        return corners + [ViewerHandle(
            id: Part.turn.handle, place: picked.turn, glyph: .round, cursor: refusal == nil ? .rotate(angle: -.pi / 2) : .notAllowed,
            isEnabled: refusal == nil, refusal: refusal, name: "Turn Points", value: count
        )]
    }

    func outlines(_ context: HandleContext) -> [ViewerOutline] {
        guard let picked = picked(context) else { return [] }
        return [
            ViewerOutline(points: Self.corners.map { $0.point(in: picked.box) }, isClosed: true, style: .guide),
            ViewerOutline(points: [CGPoint(x: picked.box.midX, y: picked.box.minY), picked.turn], isClosed: false, style: .guide),
        ]
    }

    func area(at point: CGPoint, _ context: HandleContext) -> HandleID? { nil }

    func pivot(of handle: HandleID, _ context: HandleContext) -> CGPoint? {
        guard Part(handle) == .turn, let picked = picked(context) else { return nil }
        return CGPoint(x: picked.bounds.midX, y: picked.bounds.midY)
    }

    func refusal(for handle: HandleID, _ context: HandleContext) -> HandleRefusal? {
        guard Part(handle) != nil, let located = PathHandles.locate(effectID, context) else { return nil }
        return PathHandles.driver(of: located, in: context.clip)
    }

    func optionUse(of handle: HandleID, _ context: HandleContext) -> HandleOption {
        Part(handle) == .turn ? .finer : .fromCenter
    }

    func edit(_ drag: HandleDrag, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(drag.handle), let picked = picked(context) else { return nil }
        switch part {
        case .corner(let point):
            // From the middle the corner has half as far to it, so it stays
            // under the pointer either way.
            let corner = point.point(in: picked.bounds)
            let across = (drag.option ? .center : Self.opposite(point)).point(in: picked.bounds)
            func factor(_ size: CGFloat, _ moved: CGFloat) -> Double {
                guard abs(size) >= 1 else { return 1 }
                return Double((size + moved) / size)
            }
            var x = factor(corner.x - across.x, drag.delta.dx), y = factor(corner.y - across.y, drag.delta.dy)
            if drag.shift {
                // Alike both ways, by the one that went further.
                let both = abs(x - 1) >= abs(y - 1) ? x : y
                x = both
                y = both
            }
            guard x != 1 || y != 1 else { return nil }
            return scale(picked, x: x, y: y, about: across, context)
        case .turn:
            var degrees = drag.swept * 180 / .pi * (drag.option ? 0.1 : 1)
            if drag.shift { degrees = (degrees / 15).rounded() * 15 }
            guard degrees != 0 else { return nil }
            return turn(picked, by: degrees, context)
        }
    }

    /// The arrows: a corner's make the points one percent larger or
    /// smaller, the turning handle's turn them a degree.
    func nudge(_ handle: HandleID, _ direction: NudgeDirection, step: NudgeStep, _ context: HandleContext) -> HandleEdit? {
        guard let part = Part(handle), let picked = picked(context) else { return nil }
        let up = direction == .right || direction == .up ? 1.0 : -1.0
        switch part {
        case .corner:
            let factor = 1 + up * step.multiplier / 100
            return scale(picked, x: factor, y: factor, about: CGPoint(x: picked.bounds.midX, y: picked.bounds.midY), context)
        case .turn:
            return turn(picked, by: up * step.multiplier, context)
        }
    }

    func reset(_ handle: HandleID, _ context: HandleContext) -> HandleEdit? { nil }

    func keyTargets(_ context: HandleContext) -> [HandleKeyTarget] {
        guard let picked = picked(context) else { return [] }
        let points = "\(picked.points.count) points"
        return [
            HandleKeyTarget(handle: Part.corner(.bottomRight).handle, name: "Size of Picked Points", value: points, axes: [
                HandleAxis(name: "Size of Picked Points", value: points, increment: .right, decrement: .left, larger: ("Make 10 percent larger", "Make 10 percent smaller")),
            ]),
            HandleKeyTarget(handle: Part.turn.handle, name: "Angle of Picked Points", value: points, axes: [
                HandleAxis(name: "Angle of Picked Points", value: points, increment: .right, decrement: .left, larger: ("Turn 10 degrees right", "Turn 10 degrees left")),
            ]),
        ]
    }

    // MARK: Edits

    private static func opposite(_ point: BoxPoint) -> BoxPoint {
        switch point {
        case .topLeft: .bottomRight
        case .topRight: .bottomLeft
        case .bottomRight: .topLeft
        default: .topRight
        }
    }

    private func scale(_ picked: Picked, x: Double, y: Double, about place: CGPoint, _ context: HandleContext) -> HandleEdit? {
        let move = CGAffineTransform(translationX: place.x, y: place.y).scaledBy(x: x, y: y).translatedBy(x: -place.x, y: -place.y)
        let percent = [x, y].map { HandleFormat.percent($0 * 100) }
        return write(picked, move, context, readout: percent[0] == percent[1] ? percent[0] : percent.joined(separator: ", "), actionName: "Scale Points")
    }

    private func turn(_ picked: Picked, by degrees: Double, _ context: HandleContext) -> HandleEdit? {
        let place = CGPoint(x: picked.bounds.midX, y: picked.bounds.midY)
        let move = CGAffineTransform(translationX: place.x, y: place.y).rotated(by: degrees * .pi / 180).translatedBy(x: -place.x, y: -place.y)
        return write(picked, move, context, readout: "\(HandleFormat.number(degrees))°", actionName: "Turn Points")
    }

    /// The points moved by `move`, which is in the frame, in the path's own
    /// coordinates.
    private func write(_ picked: Picked, _ move: CGAffineTransform, _ context: HandleContext, readout: String, actionName: String) -> HandleEdit? {
        let toFrame = picked.located.toFrame
        guard abs(toFrame.a * toFrame.d - toFrame.b * toFrame.c) > 1e-12 else { return nil }
        let own = toFrame.concatenating(move).concatenating(toFrame.inverted())
        var path = picked.located.path
        path.transform(picked.points, by: own)
        for index in picked.points {
            let vertex = path.vertices[index]
            path.vertices[index].point = CGPoint(x: (vertex.point.x * 10).rounded() / 10, y: (vertex.point.y * 10).rounded() / 10)
            path.vertices[index].inTangent = PenTool.tenths(vertex.inTangent)
            path.vertices[index].outTangent = PenTool.tenths(vertex.outTangent)
        }
        return PathHandles(effectID: effectID).write(
            path, picked.located, context, moving: picked.points, readout: readout, actionName: actionName
        )
    }
}

/// A rectangle dragged round a path's points to pick them (see
/// docs/shape-designer.md, "Points"). In the frame's pixels.
struct PointMarquee {
    var effectID: UUID
    /// Where the path's points are.
    var places: [CGPoint]
    var start: CGPoint
    /// The points picked as it began, and the handle.
    var before: Set<Int>
    /// Whether those inside join the ones picked before.
    var adds: Bool
    var picked: HandleID

    func rect(to now: CGPoint) -> CGRect {
        CGRect(x: min(start.x, now.x), y: min(start.y, now.y), width: abs(now.x - start.x), height: abs(now.y - start.y))
    }

    /// The points picked with the rectangle at `rect`, its edges included.
    func points(in rect: CGRect) -> Set<Int> {
        let inside = places.indices.filter { index in
            let place = places[index]
            return place.x >= rect.minX && place.x <= rect.maxX && place.y >= rect.minY && place.y <= rect.maxY
        }
        return adds ? before.union(inside) : Set(inside)
    }
}
