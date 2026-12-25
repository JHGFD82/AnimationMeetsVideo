import CoreGraphics
import CoreMedia
import Foundation

/// A clip's shapes as the Shape Designer has them (see
/// docs/shape-designer.md, "The designer").
extension TimelineClip {
    /// The shapes that can be drawn and combined, in the order of the
    /// stack: the last is in front.
    var designedShapes: [Effect] { effects.filter { EffectKind.combinableShapes.contains($0.kind) } }

    /// The shape the designer opens on: the one picked, or else the one in
    /// front.
    func designedShape(picked: UUID?) -> Effect? {
        let shapes = designedShapes
        return shapes.first { $0.id == picked } ?? shapes.last
    }
}

extension [Effect] {
    /// The outline of the shape at `index` where it is drawn, in the
    /// frame's pixels; nil for one that draws nothing.
    func shapeOutline(at index: Int, _ context: HandleContext) -> CGPath? {
        guard indices.contains(index), self[index].enabled,
              let step = ShapeStep(self[index], at: context.sourceTime, center: context.center),
              var matrix = StackFolding.placement(
                  after: index, effects: self, anchorPoint: context.clip.anchorPoint, at: context.sourceTime, center: context.center
              )
        else { return nil }
        return step.path.copy(using: &matrix)
    }

    /// The shape in front at `point`, in the frame's pixels: inside its
    /// outline, or within `reach` of it, for an open path.
    func shape(at point: CGPoint, reach: Double, _ context: HandleContext) -> UUID? {
        for index in indices.reversed() where EffectKind.combinableShapes.contains(self[index].kind) {
            guard let outline = shapeOutline(at: index, context), !outline.isEmpty else { continue }
            if self[index].isCombinableShape, outline.contains(point, using: .winding) { return self[index].id }
            let near = outline.copy(strokingWithWidth: 2 * reach, lineCap: .round, lineJoin: .round, miterLimit: 1)
            if near.contains(point, using: .winding) { return self[index].id }
        }
        return nil
    }

    /// Moves the shape `id` past the next one in front of it, or behind.
    mutating func moveShape(_ id: UUID, forward: Bool) {
        let shapes = indices.filter { EffectKind.combinableShapes.contains(self[$0].kind) }
        guard let place = shapes.firstIndex(where: { self[$0].id == id }) else { return }
        let next = forward ? place + 1 : place - 1
        guard shapes.indices.contains(next) else { return }
        let effect = remove(at: shapes[place])
        insert(effect, at: shapes[next])
    }

    /// Turns the shape `id` into a path of its outline at `time`, in its
    /// place. Returns the path; nil for one with no size then.
    mutating func convertShapeToPath(_ id: UUID, at time: CMTime) -> UUID? {
        guard let index = index(of: id), let path = self[index].convertedToPath(at: time) else { return nil }
        self[index] = path
        return path.id
    }
}
