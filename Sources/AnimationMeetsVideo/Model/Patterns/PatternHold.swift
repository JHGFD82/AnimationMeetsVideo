import CoreGraphics
import CoreMedia
import Foundation

/// What holds a whole piece of a pattern's art to its layout
/// (docs/pattern-designer.md, "Joins"): one of its places is another's image
/// under one of the layout's moves, or its own, and its Position gives way
/// to that. Kept by the Position control it was dragged by: a Transform's or
/// a shape's.
struct PatternHold: Equatable, Sendable {
    var instance: PatternInstance
    /// The place held, and the one whose image it meets. For a Transform in
    /// the pixels the clip's picture has before its effects; for a shape from
    /// its middle, in parts of its Size where it has one, so that a corner
    /// stays a corner.
    var place: CGPoint
    var of: CGPoint
}

private extension Effect {
    /// The control its holds are kept by.
    var heldControl: ControlKind { kind == .transform ? .position : .shapePosition }
}

extension [Effect] {
    /// Where a hold's place at `index` is in the frame, its Position being
    /// `position`.
    private func frame(
        _ place: CGPoint, of index: Int, position: [Double], anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint
    ) -> CGPoint {
        var moved = self
        moved[index].changeControl(self[index].heldControl) { $0.number = AnimatedValue(ComponentValue(values: position)) }
        if self[index].kind == .transform {
            let whole = StackFolding.fold(effects: moved, anchorPoint: anchorPoint, at: time, center: center).matrix
            return place.applying(whole)
        }
        let above = StackFolding.placement(after: index, effects: moved, anchorPoint: anchorPoint, at: time, center: center) ?? .identity
        let size = self[index].holdSize(at: time)
        return CGPoint(x: center.x + position[0] + place.x * size.width, y: center.y + position[1] + place.y * size.height).applying(above)
    }

    /// The Position control of each effect with a hold, as its holds have it
    /// at source time `time`: from where its keyframes put it, by the
    /// shortest way.
    func heldPositions(in plane: PatternPlane, anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> [(index: Int, kind: ControlKind, values: [Double])] {
        var stack = self
        var found: [(index: Int, kind: ControlKind, values: [Double])] = []
        for index in indices where self[index].enabled {
            let kind = self[index].heldControl
            guard let control = self[index].control(kind), control.enabled, !control.holds.isEmpty else { continue }
            let start = control.values(at: time)
            guard start.count == 2 else { continue }
            func place(_ point: CGPoint, _ position: [Double]) -> CGPoint {
                stack.frame(point, of: index, position: position, anchorPoint: anchorPoint, at: time, center: center)
            }
            guard let away = plane.correction(control.holds.map { hold in (hold.instance, place(hold.place, start), place(hold.of, start)) }) else { continue }
            // A move in the frame as one of Position.
            let here = place(.zero, start), across = place(.zero, [start[0] + 1, start[1]]) - here, down = place(.zero, [start[0], start[1] + 1]) - here
            let determinant = Double(across.dx * down.dy - across.dy * down.dx)
            guard abs(determinant) > 1e-12 else { continue }
            let values = [
                start[0] + Double(away.dx * down.dy - away.dy * down.dx) / determinant,
                start[1] + Double(across.dx * away.dy - across.dy * away.dx) / determinant,
            ]
            stack[index].changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) }
            found.append((index, kind, values))
        }
        return found
    }

    /// Holds the art whose Position the effect at `index` has to what its
    /// `places` (in the frame) have met: a line of the layout, a turning
    /// point, or one another's images. Whether it made any.
    mutating func hold(_ index: Int, by places: [CGPoint], in plane: PatternPlane, anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> Bool {
        let kind = self[index].heldControl
        guard let control = self[index].control(kind), case let position = control.values(at: time), position.count == 2 else { return false }
        let whole = StackFolding.fold(effects: self, anchorPoint: anchorPoint, at: time, center: center).matrix
        let above = StackFolding.placement(after: index, effects: self, anchorPoint: anchorPoint, at: time, center: center) ?? .identity
        let matrix = self[index].kind == .transform ? whole : above
        guard abs(matrix.a * matrix.d - matrix.b * matrix.c) > 1e-12 else { return false }
        let back = matrix.inverted(), size = self[index].holdSize(at: time), isShape = self[index].kind != .transform
        func own(_ place: CGPoint) -> CGPoint {
            let p = place.applying(back)
            return isShape ? CGPoint(x: (p.x - center.x - position[0]) / size.width, y: (p.y - center.y - position[1]) / size.height) : p
        }
        var holds = control.holds
        let held = holds.count
        for (instance, f, h) in plane.meetings(places) {
            let next = PatternHold(instance: instance, place: own(places[f]), of: own(places[h]))
            // Only what holds it further than it is already.
            guard plane.freedom(holds.map(\.instance) + [instance]) < plane.freedom(holds.map(\.instance)) else { continue }
            holds.append(next)
        }
        guard holds.count > held else { return false }
        self[index].changeControl(kind) { $0.holds = holds }
        return true
    }
}

private extension Effect {
    /// What a shape's holds are in parts of; one pixel where it has no Size.
    func holdSize(at time: CMTime) -> CGSize {
        guard kind != .transform, let control = control(.shapeSize), case let size = control.values(at: time), size.count == 2, size[0] > 0, size[1] > 0
        else { return CGSize(width: 1, height: 1) }
        return CGSize(width: size[0], height: size[1])
    }
}

extension PatternPlane {
    /// A line of a mirror or a glide, square to it, in the layout's terms; nil
    /// for a turn or a slide.
    private func normal(_ instance: PatternInstance) -> CGVector? {
        guard geometry.moves.indices.contains(instance.move) else { return nil }
        switch PlaneSymmetry(geometry.move(instance)) {
        case .mirror(_, let direction), .glide(_, let direction, _): return CGVector(dx: -direction.dy, dy: direction.dx)
        case .none, .slide, .turn: return nil
        }
    }

    private func turns(_ instance: PatternInstance) -> Bool {
        guard geometry.moves.indices.contains(instance.move) else { return false }
        if case .turn = PlaneSymmetry(geometry.move(instance)) { return true }
        return false
    }

    /// In how many directions art held under `instances` can still go.
    func freedom(_ instances: [PatternInstance]) -> Int {
        if instances.contains(where: turns) { return 0 }
        let normals = instances.compactMap(normal)
        guard let first = normals.first else { return 2 }
        return normals.contains { abs($0.dx * first.dy - $0.dy * first.dx) > 1e-6 } ? 0 : 1
    }

    /// The shortest move of the whole that has each place `f` meet the image
    /// of `h`, both moving with it: `(I − R)d = g(h) − f`. Nil with nothing
    /// to hold it.
    func correction(_ held: [(instance: PatternInstance, f: CGPoint, h: CGPoint)]) -> CGVector? {
        var line: (normal: CGVector, distance: Double)?
        for (instance, f, h) in held {
            guard let move = move(instance) else { continue }
            let gap = h.applying(move) - f
            if turns(instance) {
                let a = 1 - move.a, b = -move.c, c = -move.b, d = 1 - move.d, determinant = a * d - b * c
                return CGVector(dx: (d * gap.dx - b * gap.dy) / determinant, dy: (a * gap.dy - c * gap.dx) / determinant)
            }
            guard let normal = normal(instance) else { continue }
            // Across the line, both sides close it.
            let distance = Double(gap.dx * normal.dx + gap.dy * normal.dy) / 2
            guard let first = line else {
                line = (normal, distance)
                continue
            }
            let cross = Double(first.normal.dx * normal.dy - first.normal.dy * normal.dx)
            guard abs(cross) > 1e-6 else { continue }
            return CGVector(
                dx: (first.distance * Double(normal.dy) - distance * Double(first.normal.dy)) / cross,
                dy: (distance * Double(first.normal.dx) - first.distance * Double(normal.dx)) / cross
            )
        }
        return line.map { $0.normal * $0.distance }
    }

    /// Which of `places` are where another's image is, or their own, under a
    /// move of the layout that a drag of the whole can bring them to: turns
    /// first, which hold it by themselves, and a place's own image before
    /// another's.
    func meetings(_ places: [CGPoint]) -> [(instance: PatternInstance, f: Int, h: Int)] {
        let near = 0.01
        let known = geometry.symmetries().map(\.instance)
        let instances = known + geometry.neighbors.filter { !known.contains($0) }
        let turning = instances.filter(turns), others = instances.filter { normal($0) != nil }
        var found: [(instance: PatternInstance, f: Int, h: Int)] = []
        for instance in turning + others {
            guard let move = move(instance) else { continue }
            let images = places.map { $0.applying(move) }
            if let own = places.indices.first(where: { (images[$0] - places[$0]).length < near }) {
                found.append((instance, own, own))
                continue
            }
            search: for f in places.indices {
                for h in places.indices where (images[h] - places[f]).length < near {
                    found.append((instance, f, h))
                    break search
                }
            }
        }
        return found
    }
}

// MARK: - In a drag

extension HandleContext {
    /// `clip` with the Position of held art where its holds have it at the
    /// playhead, which its keyframes may not say.
    func held(_ clip: TimelineClip) -> TimelineClip {
        guard let plane, clip.effects.contains(where: { $0.controls.contains { !$0.holds.isEmpty } }) else { return clip }
        var clip = clip
        for (index, kind, values) in clip.effects.heldPositions(in: plane, anchorPoint: clip.anchorPoint, at: sourceTime, center: center) {
            clip.effects[index].changeControl(kind) { $0.number.set(ComponentValue(values: values), at: sourceTime) }
        }
        return clip
    }

    /// The effect whose Position a drag of `handle` writes, moving a whole
    /// piece of art; nil for any other handle.
    func movedIndex(_ handle: HandleID, by set: any ViewerHandleSet, in clip: TimelineClip) -> Int? {
        if set is TransformHandles, handle == .move { return TransformHandles.targetIndex(in: clip, self) }
        if let set = set as? ShapeHandles, handle == ShapeHandles.Part.center.handle { return clip.effects.index(of: set.effectID) }
        return nil
    }

    /// `set`'s edit for `drag`, with held art going only where its holds let
    /// it: slid along a line, or let go of with snapping lifted.
    func edit(_ drag: HandleDrag, by set: any ViewerHandleSet) -> HandleEdit? {
        guard plane != nil else { return set.edit(drag, self) }
        var context = self
        context.clip = held(clip)
        if drag.releases, let index = movedIndex(drag.handle, by: set, in: context.clip) { context.clip.effects[index].releaseHolds() }
        guard let edit = set.edit(drag, context) else { return nil }
        let clip = held(edit.applied(to: context.clip))
        return HandleEdit(change: { $0 = clip }, readout: edit.readout, actionName: edit.actionName)
    }

    /// `edit`, the last step of a drag onto what it caught on, with the
    /// whole piece of art it moves held there.
    func holding(_ edit: HandleEdit, _ handle: HandleID, by set: any ViewerHandleSet) -> HandleEdit {
        guard let plane else { return edit }
        var context = self
        context.clip = edit.applied(to: clip)
        guard let index = movedIndex(handle, by: set, in: context.clip) else { return edit }
        let places = set.snapFeatures(handle, context).filter { $0.normal == nil }.map(\.place)
        var clip = context.clip
        guard clip.effects.hold(index, by: places, in: plane, anchorPoint: clip.anchorPoint, at: sourceTime, center: center) else { return edit }
        return HandleEdit(change: { $0 = clip }, readout: edit.readout + ", joined", actionName: edit.actionName)
    }
}

extension Effect {
    /// Lets go of what holds its Position; it stays where its keyframes say.
    mutating func releaseHolds() {
        for index in controls.indices { controls[index].holds = [] }
    }
}
