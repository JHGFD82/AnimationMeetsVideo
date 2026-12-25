import CoreGraphics

/// Something of a transition's curve that can be picked and moved: a point
/// on it, or one of a point's handles.
enum TransitionCurveGrip: Hashable, Sendable {
    case point(Int)
    case handle(Int, TransitionCurve.HandleSide)

    var index: Int {
        switch self {
        case .point(let index), .handle(let index, _): index
        }
    }
}

extension TransitionCurve {
    /// Everything there is to pick, along the curve from its start.
    var grips: [TransitionCurveGrip] {
        points.indices.flatMap { index -> [TransitionCurveGrip] in
            let all: [TransitionCurveGrip] = [.handle(index, .incoming), .point(index), .handle(index, .outgoing)]
            return all.filter { place(of: $0) != nil }
        }
    }

    func isEnd(_ index: Int) -> Bool { index == 0 || index == points.count - 1 }

    /// Where it is, in the curve's own units; nil for a handle there isn't.
    func place(of grip: TransitionCurveGrip) -> CGPoint? {
        guard points.indices.contains(grip.index) else { return nil }
        let point = points[grip.index]
        let handle: CGVector? = switch grip {
        case .point: .zero
        case .handle(_, .incoming): point.inHandle
        case .handle(_, .outgoing): point.outHandle
        }
        return handle.map { point.location + $0 }
    }

    /// What a drag of `grip` moves: an end of the curve stays where it is,
    /// so its handle is pulled out of it instead.
    func pulled(by grip: TransitionCurveGrip) -> TransitionCurveGrip {
        switch grip {
        case .point(0): .handle(0, .outgoing)
        case .point(points.count - 1): .handle(points.count - 1, .incoming)
        default: grip
        }
    }

    mutating func move(_ grip: TransitionCurveGrip, to place: CGPoint) {
        guard points.indices.contains(grip.index) else { return }
        switch grip {
        case .point(let index): movePoint(index, to: place)
        case .handle(let index, let side): setHandle(side, of: index, to: place - points[index].location)
        }
    }

    /// Takes a point off the curve, or a handle off its point; false for
    /// an end, which stays.
    @discardableResult
    mutating func remove(_ grip: TransitionCurveGrip) -> Bool {
        let before = self
        switch grip {
        case .point(let index): removePoint(index)
        case .handle(let index, let side): setHandle(side, of: index, to: .zero)
        }
        return self != before
    }

    /// Adds a point halfway from the one `grip` is of to the next (or to
    /// the last, from it), without changing the curve's shape: its index.
    mutating func addPoint(after grip: TransitionCurveGrip?) -> Int? {
        let first = min(max(grip?.index ?? 0, 0), segmentCount - 1)
        return insertPoint(atTime: (points[first].time + points[first + 1].time) / 2)
    }
}
