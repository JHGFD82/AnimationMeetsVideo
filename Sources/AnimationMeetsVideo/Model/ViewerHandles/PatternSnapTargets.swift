import CoreGraphics
import CoreMedia
import Foundation

/// What a drag in the Pattern Designer can catch on beside what any
/// timeline's can (docs/pattern-designer.md, "Snapping"): the cell, the
/// layout's mirror lines and turning points, and the art of the neighboring
/// instances.
enum PatternSnapTargets {
    /// The most corners and sides one clip's art gives: a detailed outline
    /// says little by its points.
    private static let most = 64

    /// In the frame's pixels. `art` is the art's outlines at the playhead
    /// (`PatternMeasure`), of which `clipID`'s, the one dragged, is left out: its
    /// images move with it (`images`). Of its own path only the points not
    /// `moving` stay.
    static func gather(_ plane: PatternPlane, art: [ArtOutline], dragging clipID: UUID, moving: Set<Int>, path: PathHandles.Located?, name: (UUID) -> String?) -> [SnapFeature] {
        let neighbors = plane.geometry.neighbors.compactMap(plane.move)
        var targets: [SnapFeature] = []
        // The art beyond first: meeting it is what closes a gap.
        if let path {
            for (index, vertex) in path.path.vertices.enumerated() where !moving.contains(index) {
                let place = path.frame(vertex.point)
                targets += neighbors.map { .point(place.applying($0), name: "Point \(index + 1), next instance") }
            }
        }
        for (id, other) in plane.others where id != path?.effect.id && other.isShown && other.joined.vertices.count <= most {
            let of = name(other.clipID).map { " of \($0)" } ?? ""
            for (index, vertex) in other.joined.vertices.enumerated() {
                targets += neighbors.map { .point(vertex.point.applying($0), name: "Point \(index + 1)\(of), next instance") }
            }
        }
        for one in art where one.clipID != clipID {
            let features = features(of: one.path, name: one.clipID.flatMap(name))
            targets += neighbors.flatMap { move in features.map { named($0.applying(move), "\($0.name), next instance") } }
        }
        let center = CGVector(dx: plane.center.x, dy: plane.center.y)
        let far = CGFloat(plane.geometry.cellRadius * 4)
        for (_, symmetry) in plane.geometry.symmetries() {
            switch symmetry {
            case .turn(let place, _):
                targets.append(.point(place + center, name: "Turning Point"))
            case .mirror(let place, let direction):
                var line = SnapFeature.line(from: place + center + direction * -Double(far), to: place + center + direction * Double(far), name: "Mirror Line")
                line.isLimited = false
                targets.append(line)
            case .none, .slide, .glide:
                break
            }
        }
        let corners = plane.geometry.corners.map { $0 + center }
        targets += corners.map { .point($0, name: "Corner of the Cell") }
        targets.append(.point(plane.center, name: "Center of the Cell"))
        targets += corners.indices.map { .line(from: corners[$0], to: corners[($0 + 1) % corners.count], name: "Side of the Cell") }
        return targets
    }

    /// What the cell's own handles catch on: the art where it is.
    static func art(_ art: [ArtOutline], name: (UUID) -> String?) -> [SnapFeature] {
        art.flatMap { features(of: $0.path, name: $0.clipID.flatMap(name)) }
    }

    /// The instances round the home one, whose image of the dragged art
    /// moves as it does.
    static func images(_ plane: PatternPlane) -> [SnapImage] {
        plane.geometry.neighbors.compactMap { plane.move($0) }.map { SnapImage(move: $0, name: "next instance") }
    }

    private static func named(_ feature: SnapFeature, _ name: String) -> SnapFeature {
        var feature = feature
        feature.name = name
        return feature
    }

    /// The corners and straight sides of an outline, the longest sides where
    /// it has more than a few. A curve, and an outline found from pixels,
    /// gives the corners of its box.
    private static func features(of path: CGPath, name: String?) -> [SnapFeature] {
        func named(_ part: String) -> String { name.map { "\(part) of \($0)" } ?? part }
        var sides: [(CGPoint, CGPoint)] = []
        var last = CGPoint.zero, start = CGPoint.zero
        path.applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: (last, start) = (p[0], p[0])
            case .addLineToPoint:
                sides.append((last, p[0]))
                last = p[0]
            case .addQuadCurveToPoint: last = p[1]
            case .addCurveToPoint: last = p[2]
            case .closeSubpath:
                sides.append((last, start))
                last = start
            @unknown default: break
            }
        }
        sides.removeAll { ($0.1 - $0.0).length < 0.01 }
        guard !sides.isEmpty, sides.count <= most else {
            let box = path.boundingBoxOfPath
            guard !box.isNull else { return [] }
            return SnapFeature.box([BoxPoint.topLeft, .topRight, .bottomRight, .bottomLeft].map { $0.point(in: box) }, name: name)
        }
        var points: [CGPoint] = []
        for point in sides.flatMap({ [$0.0, $0.1] }) where !points.contains(where: { ($0 - point).length < 0.01 }) { points.append(point) }
        return points.map { .point($0, name: named("Corner")) } + sides.map { .line(from: $0.0, to: $0.1, name: named("Edge")) }
    }
}

extension PenTool.Outcome {
    /// Holds the point the pen has just placed to what it caught on, in a
    /// pattern: a mirror line, a turning point, or another point's image,
    /// whose handles it then has; `dragged`, that one takes the placed one's.
    mutating func joinPlaced(_ target: PenTarget, _ setting: PenTool.Setting, plane: PatternPlane?, dragged: Bool) {
        let target = made.map { PenTarget(clipID: $0.clipID, effectID: $0.effectID) } ?? target
        // One whose keyframes have points of their own takes no Joins.
        guard let plane, let picked, let located = PenTool.locate(target, in: project, setting), !located.control.hasOwnPoints else { return }
        let met = plane.met([picked], of: located.path, located.control.joins, toFrame: located.toFrame, own: target.effectID)
        guard !met.isEmpty else { return }
        project.editEffect(target.effectID, ofClip: target.clipID, in: setting.timelineID) { effect in
            let ids = effect.pathPointIDs(count: located.path.vertices.count)
            effect.changeControl(.path) { control in
                control.join(met, count: located.path.vertices.count, linkingHandles: true, ids: ids)
                let joins = control.joins, toFrame = located.toFrame
                if dragged {
                    let path = control.freePath(at: located.sourceTime)
                    let (carried, isCarried) = plane.carrying(path, joins, toFrame: toFrame) { $0.point == picked }
                    if isCarried { control.setPath(carried, at: located.sourceTime) }
                } else {
                    // At every keyframe, as the point was added.
                    control.mapPath { path in
                        let joined = plane.joining(path, joins, toFrame: toFrame)
                        for side in [TangentSide.in, .out] { path[HandleSpot(point: picked, side: side)] = joined[HandleSpot(point: picked, side: side)] }
                    }
                }
            }
        }
    }

    /// Takes along the other paths that Joins of the pen's go by, from how
    /// they were in `before`.
    mutating func carryPaths(_ target: PenTarget, from before: EditingProject, _ setting: PenTool.Setting) {
        let target = made.map { PenTarget(clipID: $0.clipID, effectID: $0.effectID) } ?? target
        guard let edited = project.clipAndLayer(target.clipID, in: setting.timelineID)?.clip, !edited.effects.joinedPathIDs.isEmpty else { return }
        // A clip just made was there with nothing joined.
        var context = PenTool.context(target, in: before, setting)
        if context == nil {
            context = PenTool.context(target, in: project, setting)
            context?.clip.effects = edited.effects.map { effect in
                var effect = effect
                effect.changeControl(.path) { $0.releaseJoins() }
                return effect
            }
            if let clip = context?.clip { context = context?.reaching(clip) }
        }
        guard let context else { return }
        project.carry(context.carries(to: edited), in: setting.timelineID)
    }
}
