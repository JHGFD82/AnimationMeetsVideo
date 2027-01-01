import CoreGraphics
import CoreMedia
import Foundation

/// How points picked on a path line up (see docs/shape-designer.md,
/// "Points").
enum PointAlignment: String, CaseIterable, Identifiable, Sendable {
    case left, center, right, top, middle, bottom

    var id: Self { self }

    var name: String {
        switch self {
        case .left: "Align Left"
        case .center: "Align Centers"
        case .right: "Align Right"
        case .top: "Align Top"
        case .middle: "Align Middles"
        case .bottom: "Align Bottom"
        }
    }

    var systemImage: String {
        switch self {
        case .left: "align.horizontal.left"
        case .center: "align.horizontal.center"
        case .right: "align.horizontal.right"
        case .top: "align.vertical.top"
        case .middle: "align.vertical.center"
        case .bottom: "align.vertical.bottom"
        }
    }
}

extension FreePath {
    /// The box round `points`; nil without any.
    func bounds(of points: Set<Int>) -> CGRect? {
        let places = points.filter(vertices.indices.contains).map { vertices[$0].point }
        guard let first = places.first else { return nil }
        return places.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// Moves `points` level or upright with the one farthest that way, or
    /// onto the middle of them all.
    mutating func align(_ points: Set<Int>, _ alignment: PointAlignment) {
        guard let box = bounds(of: points) else { return }
        for index in points where vertices.indices.contains(index) {
            switch alignment {
            case .left: vertices[index].point.x = box.minX
            case .center: vertices[index].point.x = box.midX
            case .right: vertices[index].point.x = box.maxX
            case .top: vertices[index].point.y = box.minY
            case .middle: vertices[index].point.y = box.midY
            case .bottom: vertices[index].point.y = box.maxY
            }
        }
    }

    /// Spaces `points` evenly between the two farthest apart, across or
    /// down, in the order they are in that way.
    mutating func space(_ points: Set<Int>, across: Bool) {
        func along(_ index: Int) -> CGFloat { across ? vertices[index].point.x : vertices[index].point.y }
        let order = points.filter(vertices.indices.contains).sorted { (along($0), $0) < (along($1), $1) }
        guard order.count > 2, let first = order.first, let last = order.last else { return }
        let start = along(first), step = (along(last) - start) / CGFloat(order.count - 1)
        for (place, index) in order.enumerated() {
            if across { vertices[index].point.x = start + step * CGFloat(place) } else { vertices[index].point.y = start + step * CGFloat(place) }
        }
    }

    /// Moves `points` as `transform` does, their tangents with them.
    mutating func transform(_ points: Set<Int>, by transform: CGAffineTransform) {
        func turned(_ v: CGVector) -> CGVector {
            CGVector(dx: v.dx * transform.a + v.dy * transform.c, dy: v.dx * transform.b + v.dy * transform.d)
        }
        for index in points where vertices.indices.contains(index) {
            vertices[index].point = vertices[index].point.applying(transform)
            vertices[index].inTangent = turned(vertices[index].inTangent)
            vertices[index].outTangent = turned(vertices[index].outTangent)
        }
    }

    /// Whether vertex `index` is a corner that can be rounded: straight on
    /// either side.
    func isRoundable(_ index: Int) -> Bool {
        let n = vertices.count
        guard vertices.indices.contains(index), n >= 3, closed || (index > 0 && index < n - 1) else { return false }
        return isStraight(index) && isStraight((index + n - 1) % n)
    }

    /// Rounds the corners `points` by `radius`, or as much as half of the
    /// shorter side beside each allows: each becomes two points with an
    /// arc between. Every one of them, whatever its shape here, since each
    /// keyframe has to end with as many points; one that has no corner to
    /// round keeps its shape.
    mutating func roundCorners(_ points: Set<Int>, radius: Double) {
        let from = self, n = vertices.count
        var made: [Vertex] = []
        for index in vertices.indices {
            let vertex = vertices[index]
            guard points.contains(index) else {
                made.append(vertex)
                continue
            }
            let previous = from.vertices[(index + n - 1) % n].point, next = from.vertices[(index + 1) % n].point
            let back = previous - vertex.point, on = next - vertex.point
            let a = back.length, b = on.length
            guard from.isRoundable(index), a > 0, b > 0, radius > 0 else {
                made += [Vertex(vertex.point, in: vertex.inTangent, id: vertex.id), Vertex(vertex.point, out: vertex.outTangent)]
                continue
            }
            let angle = acos((Double(back.dx * on.dx + back.dy * on.dy) / (a * b)).clamped(between: -1, and: 1))
            // How far from the corner the arc begins, and the length of the
            // tangents that draw it.
            let reach = min(radius / max(tan(angle / 2), 1e-6), min(a, b) / 2)
            let arc = 4.0 / 3 * tan((.pi - angle) / 4) * reach * tan(angle / 2)
            let toPrevious = back / a, toNext = on / b
            made.append(Vertex(vertex.point + toPrevious * reach, out: toPrevious * -arc, id: vertex.id))
            made.append(Vertex(vertex.point + toNext * reach, in: toNext * -arc))
        }
        vertices = made
    }

    /// Opens a closed path at vertex `index`, which becomes both its ends.
    mutating func cut(at index: Int) {
        guard closed, vertices.indices.contains(index) else { return }
        var turned = Array(vertices[index...] + vertices[..<index])
        var end = turned[0]
        end.outTangent = .zero
        end.id = nil
        turned[0].inTangent = .zero
        vertices = turned + [end]
        closed = false
    }

    /// An open path's two parts, cut at vertex `index`, which ends the one
    /// and starts the other.
    func parts(cutAt index: Int) -> (first: FreePath, second: FreePath)? {
        guard !closed, index > 0, index < vertices.count - 1 else { return nil }
        var first = Array(vertices[...index]), second = Array(vertices[index...])
        first[first.count - 1].outTangent = .zero
        second[0].inTangent = .zero
        for index in second.indices { second[index].id = nil }
        return (FreePath(vertices: first), FreePath(vertices: second))
    }

    /// This open path and `other` as one, joined at the ends nearest each
    /// other: into one point where they are within `reach`, else by a
    /// straight stretch. Closed when its own ends then meet as well.
    func joined(to other: FreePath, reach: Double) -> FreePath? {
        guard !closed, !other.closed, let start = vertices.first?.point, let end = vertices.last?.point,
              let otherStart = other.vertices.first?.point, let otherEnd = other.vertices.last?.point
        else { return nil }
        let ways: [(distance: Double, first: FreePath, second: FreePath)] = [
            ((otherStart - end).length, self, other),
            ((otherEnd - end).length, self, PenTool.reversed(other)),
            ((otherStart - start).length, PenTool.reversed(self), other),
            ((otherEnd - start).length, PenTool.reversed(self), PenTool.reversed(other)),
        ]
        guard let nearest = ways.min(by: { $0.distance < $1.distance }) else { return nil }
        var points = nearest.first.vertices, more = nearest.second.vertices
        if nearest.distance <= reach {
            points[points.count - 1].outTangent = more[0].outTangent
            more.removeFirst()
        }
        points += more
        if points.count > 2, let first = points.first, let last = points.last, (last.point - first.point).length <= reach {
            points[0].inTangent = last.inTangent
            points.removeLast()
            return FreePath(vertices: points, closed: true)
        }
        return FreePath(vertices: points)
    }
}

extension EffectControl {
    /// Changes the path at `time`, to a tenth of a pixel: a keyframe there
    /// when it is animated. For what keeps its points as many as they are.
    mutating func editPath(at time: CMTime, _ change: (inout FreePath) -> Void) {
        var path = freePath(at: time)
        let before = path
        change(&path)
        guard path != before, path.vertices.count == before.vertices.count else { return }
        for index in path.vertices.indices where path.vertices[index] != before.vertices[index] {
            let point = path.vertices[index].point
            path.vertices[index].point = CGPoint(x: (point.x * 10).rounded() / 10, y: (point.y * 10).rounded() / 10)
            path.vertices[index].inTangent = PenTool.tenths(path.vertices[index].inTangent)
            path.vertices[index].outTangent = PenTool.tenths(path.vertices[index].outTangent)
        }
        setPath(path, at: time)
    }
}

/// Paths of one stack cut and joined.
extension [Effect] {
    /// Cuts the path `id` at its point `index`: a closed one opens there,
    /// an open one becomes two, the second right below the first. Returns
    /// the second. The point is the path's at source time `time`.
    @discardableResult
    mutating func cutPath(_ id: UUID, at index: Int, time: CMTime = .zero) -> UUID? {
        guard let at = self.index(of: id), let control = self[at].control(.path) else { return nil }
        if control.closed {
            self[at].changeControl(.path) { $0.mapPath(points: [index], at: time) { path, at in at.first.map { path.cut(at: $0) } } }
            return nil
        }
        guard control.freePath(at: time).parts(cutAt: index) != nil else { return nil }
        var second = self[at].duplicated(named: Effect.make(self[at].kind, among: self).name)
        self[at].changeControl(.path) { $0.mapPath(points: [index], at: time) { path, at in if let parts = at.first.flatMap(path.parts) { path = parts.first } } }
        second.changeControl(.path) {
            $0.joins = []
            $0.pointIDs = []
            $0.mapPath(points: [index], at: time) { path, at in if let parts = at.first.flatMap(path.parts) { path = parts.second } }
        }
        insert(second, at: at + 1)
        return second.id
    }

    /// Why the paths `ids` can't be joined end to end; nil when they can.
    func whyNotJoined(_ ids: Set<UUID>) -> String? {
        let paths = indices.filter { ids.contains(self[$0].id) }
        guard paths.count == 2, paths.allSatisfy({ self[$0].kind == .path }) else { return "Pick two open paths first" }
        guard paths.allSatisfy({ self[$0].control(.path)?.closed == false }) else { return "A closed path has no ends to join" }
        guard paths.allSatisfy({ self[$0].control(.path)?.isAnimated == false }) else { return "Take the keyframes off their paths first" }
        let between = self[paths[0]..<paths[1]].dropFirst().first { $0.enabled && !$0.kind.drawsShape && !$0.kind.isKeyframing }
        return between.map { "\u{201C}\($0.displayName)\u{201D} is between the paths. Move it below them first" }
    }

    /// Joins the two open paths `ids` into the first of them, at their
    /// nearest ends, as they stand at `time`. Returns it.
    @discardableResult
    mutating func joinPaths(_ ids: Set<UUID>, at time: CMTime) -> UUID? {
        guard whyNotJoined(ids) == nil else { return nil }
        let at = indices.filter { ids.contains(self[$0].id) }
        guard let first = self[at[0]].control(.path)?.freePath(at: time), var second = self[at[1]].control(.path)?.freePath(at: time) else { return nil }
        // In the first one's coordinates: each is measured from its Position.
        let apart = self[at[1]].pathOrigin(at: time, center: .zero) - self[at[0]].pathOrigin(at: time, center: .zero)
        for index in second.vertices.indices {
            second.vertices[index].point = second.vertices[index].point + apart
            second.vertices[index].id = nil
        }
        guard let joined = first.joined(to: second, reach: 1) else { return nil }
        self[at[0]].changeControl(.path) { $0.setPath(joined, at: time) }
        remove(at: at[1])
        return self[at[0]].id
    }
}
