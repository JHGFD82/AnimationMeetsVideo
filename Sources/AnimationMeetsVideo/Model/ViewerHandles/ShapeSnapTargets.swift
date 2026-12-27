import CoreGraphics
import CoreMedia
import Foundation

/// What a drag can catch on in the shapes of a clip (see
/// docs/viewer-handles.md, "Snapping"): each one's box with its edges and
/// center, and the points of a path, a polygon or a star.
enum ShapeSnapTargets {
    /// The shapes of the clip in `context` but `effectID` and those
    /// `moving` with it, in the frame's pixels where the rest of the stack puts them.
    static func shapes(_ context: HandleContext, excluding effectID: UUID? = nil, moving: Set<UUID> = []) -> [SnapFeature] {
        let effects = TransformHandles.shownEffects(context.clip, upTo: context.shownUpTo)
        var targets: [SnapFeature] = []
        for (index, effect) in effects.enumerated() where effect.id != effectID && !moving.contains(effect.id) && effect.enabled && effect.kind.drawsShape {
            guard let shape = ShapeStep(effect, at: context.sourceTime, center: context.center),
                  let matrix = StackFolding.placement(
                      after: index, effects: effects, anchorPoint: context.clip.anchorPoint, at: context.sourceTime, center: context.center
                  )
            else { continue }
            let name = effect.displayName
            targets += shape.vertices.enumerated().map { .point($1.applying(matrix), name: "Point \($0 + 1) of \(name)") }
            let box = shape.path.boundingBoxOfPath
            guard !box.isNull else { continue }
            let corners = [BoxPoint.topLeft, .topRight, .bottomRight, .bottomLeft].map { $0.point(in: box).applying(matrix) }
            targets += SnapFeature.box(corners, name: name, middleLines: true)
        }
        return targets
    }

    /// The points of the path itself but those `moving`, and the level and
    /// upright lines through them, for a point to line up with.
    static func points(of located: PathHandles.Located, moving: Set<Int> = []) -> [SnapFeature] {
        located.path.vertices.indices.filter { !moving.contains($0) }.flatMap { index -> [SnapFeature] in
            let place = located.frame(located.path.vertices[index].point), name = "Point \(index + 1)"
            return [
                .point(place, name: name),
                .through(place, normal: CGVector(dx: 0, dy: 1), name: "Level with \(name)"),
                .through(place, normal: CGVector(dx: 1, dy: 0), name: "In Line with \(name)"),
            ]
        }
    }
}

extension SnapFeature {
    /// The endless line through `place` square to `normal` (one long),
    /// drawn from there to what met it.
    static func through(_ place: CGPoint, normal: CGVector, name: String) -> SnapFeature {
        SnapFeature(place: place, normal: normal, ends: [place, place], name: name)
    }
}

extension ShapeStep {
    /// The points it is drawn through, for one that has some: a path's,
    /// a polygon's or a star's. In the frame's pixels.
    var vertices: [CGPoint] {
        switch outline {
        case .path(let path, let origin):
            path.vertices.map { CGPoint(x: $0.point.x + origin.x, y: $0.point.y + origin.y) }
        case .polygon(let center, let points, let radius, let inner, _, let rotation):
            Self.polygonPoints(center: center, points: points, radius: radius, innerRadius: inner, rotation: rotation)
        default: []
        }
    }
}
