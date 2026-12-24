import CoreGraphics
import CoreMedia
import Foundation

/// One handle of a path: a point's tangent on one side.
struct HandleSpot: Hashable, Sendable {
    var point: Int
    var side: TangentSide
}

extension FreePath {
    subscript(_ spot: HandleSpot) -> CGVector {
        get { spot.side == .in ? vertices[spot.point].inTangent : vertices[spot.point].outTangent }
        set { if spot.side == .in { vertices[spot.point].inTangent = newValue } else { vertices[spot.point].outTangent = newValue } }
    }
}

/// The handles of points held to one another's images, and where the pen
/// offers a point's image on the cell's other edges
/// (docs/pattern-designer.md, "Joins").
extension PatternPlane {
    /// The handle another is the image of, and the move from it in the
    /// path's coordinates.
    struct HandleImage {
        var source: HandleSpot
        var move: CGAffineTransform

        func image(_ tangent: CGVector) -> CGVector {
            CGVector(dx: move.a * tangent.dx + move.c * tangent.dy, dy: move.b * tangent.dx + move.d * tangent.dy)
        }

        /// The other way: what the source has to be for `tangent`.
        func origin(_ tangent: CGVector) -> CGVector { HandleImage(source: source, move: move.inverted()).image(tangent) }
    }

    /// Each handle of `path` that is worked out from another.
    func handleImages(_ path: FreePath, _ joins: [PatternJoin], toFrame: CGAffineTransform) -> [HandleSpot: HandleImage] {
        guard joins.contains(where: { $0.source != nil }), abs(toFrame.a * toFrame.d - toFrame.b * toFrame.c) > 1e-12 else { return [:] }
        let index = Self.index(path), back = toFrame.inverted(), n = path.vertices.count
        /// The first image each point is, as its place goes by.
        var held: [Int: (join: PatternJoin, source: Int, move: CGAffineTransform)] = [:]
        for join in joins {
            guard let i = index[join.point], held[i] == nil, let source = join.source.flatMap({ index[$0] }), source != i, let move = move(join.instance)
            else { continue }
            held[i] = (join, source, move)
        }
        func own(_ move: CGAffineTransform) -> CGAffineTransform { toFrame.concatenating(move).concatenating(back) }
        var images: [HandleSpot: HandleImage] = [:]
        for (i, one) in held where one.join.linksHandles {
            for side in [TangentSide.in, .out] {
                images[HandleSpot(point: i, side: side)] = HandleImage(source: HandleSpot(point: one.source, side: side), move: own(one.move))
            }
        }
        // A stretch between two points held to the image of another's ends
        // is that one's image, its curve too, whichever way round it runs.
        for i in 0..<path.segmentCount {
            let next = path.segmentEnd(i)
            guard let a = held[i], let b = held[next], a.join.instance == b.join.instance else { continue }
            let from = a.source, to = b.source, sides: (TangentSide, TangentSide)
            if to == (from + 1) % n, path.closed || to > from {
                sides = (.out, .in)
            } else if from == (to + 1) % n, path.closed || from > to {
                sides = (.in, .out)
            } else {
                continue
            }
            images[HandleSpot(point: i, side: .out)] = HandleImage(source: HandleSpot(point: from, side: sides.0), move: own(a.move))
            images[HandleSpot(point: next, side: .in)] = HandleImage(source: HandleSpot(point: to, side: sides.1), move: own(a.move))
        }
        // And one from a point to its own image, under a move that undoes
        // itself, is the same either way along.
        for (i, one) in held {
            let twice = one.move.concatenating(one.move), j = one.source
            guard abs(twice.a - 1) + abs(twice.b) + abs(twice.tx) + abs(twice.ty) < 1e-6 * max(1, geometry.cellRadius) else { continue }
            if j == (i + 1) % n, path.closed || j > i {
                images[HandleSpot(point: i, side: .out)] = HandleImage(source: HandleSpot(point: j, side: .in), move: own(one.move))
            } else if i == (j + 1) % n, path.closed || i > j {
                images[HandleSpot(point: i, side: .in)] = HandleImage(source: HandleSpot(point: j, side: .out), move: own(one.move))
            }
        }
        return images
    }

    /// The handle at `spot` as the one it comes from in the end makes it.
    func resolved(_ spot: HandleSpot, in path: FreePath, _ images: [HandleSpot: HandleImage]) -> CGVector {
        var steps: [HandleImage] = [], at = spot, passed: Set<HandleSpot> = [spot]
        while let image = images[at], passed.insert(image.source).inserted {
            steps.append(image)
            at = image.source
        }
        return steps.reversed().reduce(path[at]) { $1.image($0) }
    }

    /// `path` with each handle that was `changed`, and is another's image,
    /// taken to the one it comes from, and everything joined after it: so
    /// either of two linked handles moves both. Whether any was.
    func carrying(
        _ path: FreePath, _ joins: [PatternJoin], toFrame: CGAffineTransform, changed: (HandleSpot) -> Bool
    ) -> (path: FreePath, carried: Bool) {
        let images = handleImages(path, joins, toFrame: toFrame)
        var moved: [HandleSpot: CGVector] = [:]
        for spot in images.keys.filter(changed).sorted(by: { ($0.point, $0.side == .in ? 0 : 1) < ($1.point, $1.side == .in ? 0 : 1) }) {
            var at = spot, tangent = path[spot], passed: Set<HandleSpot> = [spot]
            while let image = images[at], passed.insert(image.source).inserted {
                tangent = image.origin(tangent)
                at = image.source
            }
            // Changed itself, it has the last word.
            if moved[at] == nil, !changed(at) { moved[at] = tangent }
        }
        var result = path
        for (spot, tangent) in moved {
            let isAlone = moved[HandleSpot(point: spot.point, side: spot.side == .in ? .out : .in)] == nil
            result = PathHandles.moving(tangent: spot.side, of: spot.point, in: result, to: tangent, keepsPair: isAlone && path.kind(of: spot.point) == .ease)
        }
        return (joining(result, joins, toFrame: toFrame), !moved.isEmpty)
    }

    // MARK: On the cell's other edges

    /// A point's image where the cell's edge meets a neighbor's, for the pen
    /// to offer.
    struct EdgeImage: Equatable {
        /// The point it is the image of.
        var source: Int
        /// The other path that is a point of; nil for the same one.
        var path: UUID?
        /// In the frame's pixels: the point, and the ends of its handles;
        /// nil for one it hasn't.
        var place: CGPoint
        var inEnd: CGPoint?
        var outEnd: CGPoint?
    }

    /// For each point of `path` on the cell's edge, where the layout has the
    /// same point again on it, as long as the path has none there: across on
    /// Grid, shifted on Brick, turned on Pinwheel. A mirror line is its own
    /// image, so a point on one has no other.
    func edgeImages(of path: FreePath, toFrame: CGAffineTransform) -> [EdgeImage] {
        let near = 0.01, center = CGVector(dx: center.x, dy: center.y)
        func isOnEdge(_ place: CGPoint) -> Bool { abs(geometry.depth(of: place + -center)) < near }
        let places = path.vertices.map { $0.point.applying(toFrame) }
        let onEdge = places.indices.filter { isOnEdge(places[$0]) }
        guard !onEdge.isEmpty else { return [] }
        let fixing = geometry.symmetries().compactMap { one -> CGAffineTransform? in
            switch one.symmetry {
            case .mirror, .turn: move(one.instance)
            case .none, .slide, .glide: nil
            }
        }
        let neighbors = geometry.neighbors.compactMap(move)
        var found: [EdgeImage] = []
        for i in onEdge where !fixing.contains(where: { (places[i].applying($0) - places[i]).length < near }) {
            let vertex = path.vertices[i]
            for move in neighbors {
                let place = places[i].applying(move)
                guard isOnEdge(place), !(places + found.map(\.place)).contains(where: { ($0 - place).length < near }) else { continue }
                func end(_ tangent: CGVector) -> CGPoint? { tangent == .zero ? nil : (vertex.point + tangent).applying(toFrame).applying(move) }
                found.append(EdgeImage(source: i, place: place, inEnd: end(vertex.inTangent), outEnd: end(vertex.outTangent)))
            }
        }
        return found
    }
}

// MARK: - On the path's control

extension EffectControl {
    /// The points whose handles move with point `index`'s, itself among
    /// them: those linked to one another through any number of Joins.
    func linkedPoints(with index: Int) -> Set<Int> {
        guard pointIDs.indices.contains(index) else { return [index] }
        let links = joins.filter { $0.linksHandles }
        var ids: Set<UUID> = [pointIDs[index]], count = 0
        while count != ids.count {
            count = ids.count
            for link in links {
                guard let source = link.source, ids.contains(link.point) || ids.contains(source) else { continue }
                ids.formUnion([link.point, source])
            }
        }
        return Set(pointIDs.indices.filter { ids.contains(pointIDs[$0]) })
    }

    /// Whether point `index` is another's image, whose handles its own could
    /// be linked to.
    func isImage(_ index: Int) -> Bool {
        pointIDs.indices.contains(index) && joins.contains { $0.point == pointIDs[index] && $0.source != nil }
    }

    /// Links point `index`'s handles to those of the point it is the image
    /// of, or lets them and its images' go their own way.
    mutating func linkHandles(of index: Int, _ links: Bool) {
        guard pointIDs.indices.contains(index) else { return }
        let id = pointIDs[index]
        for i in joins.indices where joins[i].source != nil && (joins[i].point == id || !links && joins[i].source == id) { joins[i].linksHandles = links }
    }
}

extension HandleContext {
    /// `edited`, this context's clip with the path of `effectID` edited,
    /// with the handles changed taken to those they are linked to.
    func carryingHandles(_ edited: TimelineClip, _ effectID: UUID) -> TimelineClip {
        // Another path's go along first, or they would take these back.
        guard let plane = reaching(edited).plane, let index = edited.effects.index(of: effectID), let control = edited.effects[index].control(.path), !control.joins.isEmpty,
              let before = PathHandles.locate(effectID, self)
        else { return edited }
        // As its keyframes have it, or as its Joins do: an edit starts from
        // either.
        let was = [before.control.freePath(at: sourceTime), before.path].map { path in
            Dictionary(path.vertices.compactMap { vertex in vertex.id.map { ($0, vertex) } }) { first, _ in first }
        }
        let now = control.freePath(at: sourceTime)
        let (path, carried) = plane.carrying(now, control.joins, toFrame: before.toFrame) { spot in
            guard let id = now.vertices[spot.point].id else { return false }
            return was.allSatisfy { old in
                old[id].map { (spot.side == .in ? $0.inTangent : $0.outTangent) != now[spot] } ?? false
            }
        }
        // A keyframe isn't made only to say what the Joins do.
        guard path != now, carried || !control.isAnimated else { return edited }
        var clip = edited
        clip.effects[index].changeControl(.path) { $0.setPath(path, at: sourceTime) }
        return clip
    }
}
