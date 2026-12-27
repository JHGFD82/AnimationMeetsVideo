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
    /// frame's pixels; the box round its letters for text, which is easier
    /// to click. Nil for one that draws nothing.
    func shapeOutline(at index: Int, _ context: HandleContext) -> CGPath? {
        guard indices.contains(index), self[index].enabled,
              let step = ShapeStep(self[index], at: context.sourceTime, center: context.center),
              var matrix = StackFolding.placement(
                  after: index, effects: self, anchorPoint: context.clip.anchorPoint, at: context.sourceTime, center: context.center
              )
        else { return nil }
        let outline = step.path
        guard self[index].kind == .text, !outline.isEmpty else { return outline.copy(using: &matrix) }
        return CGPath(rect: outline.boundingBoxOfPath, transform: &matrix)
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

    /// The shapes' IDs from back to front.
    private var shapeOrder: [UUID] { filter { EffectKind.combinableShapes.contains($0.kind) }.map(\.id) }

    /// Moves the shapes `ids` together, in the order they have, to between
    /// two others: `gap` counts from 0, behind every shape, to the number of
    /// them, in front. What is between shapes in the stack, a Transform say,
    /// stays behind those brought past it. `place` says which group they are
    /// in there.
    mutating func moveShapes(_ ids: Set<UUID>, toGap gap: Int, _ place: ShapeGroupPlace = .automatic) {
        reorderShapes(ids, toGap: gap)
        settleShapeGroups(of: ids, place)
    }

    private mutating func reorderShapes(_ ids: Set<UUID>, toGap gap: Int) {
        let order = shapeOrder, moved = order.filter(ids.contains)
        guard let rearmost = moved.first.flatMap(order.firstIndex(of:)), (0...order.count).contains(gap) else { return }
        let behind = order[..<gap].last { !ids.contains($0) }, ahead = order[gap...].first { !ids.contains($0) }
        guard behind != nil || ahead != nil else { return }
        let blocks = withShapeBlocks(Set(moved)), shapes = filter { blocks.contains($0.id) }
        removeAll { blocks.contains($0.id) }
        // Right past what they were brought in front of, or right behind
        // what they were sent behind.
        if let behind, rearmost < gap || ahead == nil, let index = index(of: behind) {
            insert(contentsOf: shapes, at: shapeBlock(at: index).upperBound + 1)
        } else if let ahead, let index = index(of: ahead) {
            insert(contentsOf: shapes, at: index)
        }
    }

    /// Whether `arrangeShapes` would move any.
    func canArrangeShapes(_ ids: Set<UUID>, _ arrangement: ShapeArrangement) -> Bool {
        let order = shapeOrder, moved = order.filter(ids.contains)
        guard !moved.isEmpty else { return false }
        return !(arrangement.isForward ? order.suffix(moved.count) : order.prefix(moved.count)).elementsEqual(moved)
    }

    /// Brings the shapes `ids` forward or sends them back, past the next one
    /// or all of them. Several stay together, from the frontmost or the
    /// rearmost of them. A group is one to pass, but for shapes of it.
    mutating func arrangeShapes(_ ids: Set<UUID>, _ arrangement: ShapeArrangement) {
        guard canArrangeShapes(ids, arrangement) else { return }
        let order = shapeOrder, places = order.indices.filter { ids.contains(order[$0]) }
        guard let first = places.first, let last = places.last else { return }
        switch arrangement {
        case .toFront: moveShapes(ids, toGap: order.count)
        case .forward: moveShapes(ids, toGap: self.gap(Swift.min(last + 2, order.count), clearOfGroupsFor: ids, forward: true))
        case .backward: moveShapes(ids, toGap: self.gap(Swift.max(first - 1, 0), clearOfGroupsFor: ids, forward: false))
        case .toBack: moveShapes(ids, toGap: 0)
        }
    }

    /// Turns the shape `id` into a path of its outline at `time`, in its
    /// place. Returns the path; nil for one with no size then.
    mutating func convertShapeToPath(_ id: UUID, at time: CMTime) -> UUID? {
        guard let index = index(of: id), let path = self[index].convertedToPath(at: time) else { return nil }
        self[index] = path
        return path.id
    }
}

/// Where a shape goes among a clip's shapes, as Illustrator's Arrange has it.
enum ShapeArrangement: CaseIterable, Identifiable, Sendable {
    case toFront, forward, backward, toBack

    var id: Self { self }

    var isForward: Bool { self == .toFront || self == .forward }

    var name: String {
        switch self {
        case .toFront: "Bring to Front"
        case .forward: "Bring Forward"
        case .backward: "Send Backward"
        case .toBack: "Send to Back"
        }
    }
}

extension EditingProject {
    /// Puts a copy of the shape `id` right in front of it, text with what
    /// animates it. Returns the copy.
    mutating func duplicateShape(_ id: UUID, ofClip clipID: UUID, in timelineID: UUID) -> UUID? {
        guard let stack = clipAndLayer(clipID, in: timelineID)?.clip.effects, let index = stack.index(of: id) else { return nil }
        let block = stack.shapeBlock(at: index)
        guard block.count > 1, let bundle = bundle(ofEffects: stack.withShapeBlocks([id]), fromClip: clipID, in: timelineID) else {
            return duplicateEffect(id, ofClip: clipID, in: timelineID)
        }
        let made = Set(paste(bundle, ontoClip: clipID, in: timelineID, at: block.upperBound + 1))
        guard let copy = clipAndLayer(clipID, in: timelineID)?.clip.designedShapes.first(where: { made.contains($0.id) })?.id else { return nil }
        // In its group, as `duplicateEffect` leaves one.
        editClip(clipID, in: timelineID) { clip in
            if let index = clip.effects.index(of: copy) { clip.effects[index].shapeGroup = stack.first(id: id)?.shapeGroup }
        }
        return copy
    }
}
