import CoreGraphics
import CoreMedia
import Foundation

/// Joins from one path of a pattern to another (docs/pattern-designer.md,
/// "Joins"). A `PatternPlane` has the other paths with it, where they are in
/// the frame, so that whatever works a Join out through one, the drawing,
/// the handles and the pen, finds them there.
struct OtherPath: Equatable, Sendable {
    var clipID: UUID
    /// The path as its keyframes have it, and as its own Joins do, both in
    /// the frame's pixels.
    var drawn: FreePath
    var joined: FreePath
    var joins: [PatternJoin]
    /// From its own coordinates to the frame's.
    var toFrame: CGAffineTransform
    /// The moment of its clip shown, where an edit of it lands.
    var sourceTime: CMTime
    /// Whether it shows at the playhead, and so is there to be joined to.
    var isShown = true
}

/// One of `PatternPlane.others`, changed by what another path's edit took
/// along.
struct PathCarry: Equatable {
    var clipID: UUID
    var effectID: UUID
    var sourceTime: CMTime
    /// Points by index, in the path's own coordinates.
    var vertices: [Int: FreePath.Vertex]
    /// The IDs its points are named by, given with the first Join to one.
    var pointIDs: [UUID]
}

extension FreePath {
    /// The path with `transform` made of its coordinates.
    func applying(_ transform: CGAffineTransform) -> FreePath {
        var path = self
        for index in path.vertices.indices { path.vertices[index] = path.vertices[index].applying(transform) }
        return path
    }
}

extension FreePath.Vertex {
    func applying(_ transform: CGAffineTransform) -> FreePath.Vertex {
        func turned(_ v: CGVector) -> CGVector {
            CGVector(dx: transform.a * v.dx + transform.c * v.dy, dy: transform.b * v.dx + transform.d * v.dy)
        }
        return FreePath.Vertex(point.applying(transform), in: turned(inTangent), out: turned(outTangent), id: id)
    }
}

extension PatternPlane {
    /// A handle that is another path's under a move, in the frame's pixels.
    struct OtherHandle {
        var path: UUID
        var spot: HandleSpot
        var move: CGAffineTransform
    }

    /// Where a Join to another path holds its point, in the frame's pixels.
    func place(_ join: PatternJoin) -> CGPoint? {
        guard let path = join.path.flatMap({ others[$0]?.joined }), let i = path.index(of: join.source), let move = move(join.instance) else { return nil }
        return path.vertices[i].point.applying(move)
    }

    /// The handles of `path` that are another path's: those linked, and
    /// those of a stretch whose two ends are held to the ends of one of the
    /// other's.
    func otherHandles(_ path: FreePath, _ joins: [PatternJoin]) -> [HandleSpot: OtherHandle] {
        guard joins.contains(where: { $0.path != nil }) else { return [:] }
        let index = Self.index(path)
        var held: [Int: (join: PatternJoin, path: UUID, source: Int, move: CGAffineTransform)] = [:]
        for join in joins {
            guard let id = join.path, let i = index[join.point], held[i] == nil, let source = others[id]?.joined.index(of: join.source), let move = move(join.instance)
            else { continue }
            held[i] = (join, id, source, move)
        }
        var found: [HandleSpot: OtherHandle] = [:]
        for (i, one) in held where one.join.linksHandles {
            for side in [TangentSide.in, .out] {
                found[HandleSpot(point: i, side: side)] = OtherHandle(path: one.path, spot: HandleSpot(point: one.source, side: side), move: one.move)
            }
        }
        for i in 0..<path.segmentCount {
            let next = path.segmentEnd(i)
            guard let a = held[i], let b = held[next], a.path == b.path, a.join.instance == b.join.instance, let other = others[a.path]?.joined,
                  let sides = other.sides(from: a.source, to: b.source)
            else { continue }
            found[HandleSpot(point: i, side: .out)] = OtherHandle(path: a.path, spot: HandleSpot(point: a.source, side: sides.0), move: a.move)
            found[HandleSpot(point: next, side: .in)] = OtherHandle(path: a.path, spot: HandleSpot(point: b.source, side: sides.1), move: a.move)
        }
        return found
    }

    /// Works out where each of the others is by its own Joins. Two paths may
    /// each have a point held to the other's, so it goes round until all of
    /// them stay.
    mutating func settle() {
        for id in Array(others.keys) {
            let drawn = others[id]?.drawn ?? FreePath()
            others[id]?.joined = drawn
        }
        let held = others.filter { !$0.value.joins.isEmpty }.keys.sorted { $0.uuidString < $1.uuidString }
        for _ in 0...(held.reduce(0) { $0 + (others[$1]?.joins.count ?? 0) }) {
            var isDone = true
            for id in held {
                guard let other = others[id] else { continue }
                let joined = joining(other.drawn, other.joins, toFrame: .identity)
                if joined != other.joined { isDone = false }
                others[id]?.joined = joined
            }
            if isDone { return }
        }
    }

    /// Whether what holds `point` of `path` comes, through any number of
    /// Joins, from `target` of `own`: held to it in turn, it would go round.
    func comes(_ point: UUID?, of path: UUID, from target: UUID?, of own: UUID?, _ joins: [PatternJoin]) -> Bool {
        guard let target, let own else { return false }
        var at = (path, point), steps = 0
        while let id = at.1, steps <= 1000 {
            if at.0 == own, id == target { return true }
            guard let join = (at.0 == own ? joins : others[at.0]?.joins ?? []).first(where: { $0.point == id && $0.source != nil }) else { return false }
            at = (join.path ?? at.0, join.source)
            steps += 1
        }
        return true
    }

    // MARK: Taking the others along

    /// Moves the point `join` holds one to, or the one that holds it in turn,
    /// for the held point to be at `place`.
    mutating func carry(_ join: PatternJoin, to place: CGPoint) {
        guard var path = join.path, var id = join.source, let move = move(join.instance) else { return }
        var place = place.applying(move.inverted())
        for _ in 0..<1000 {
            guard let next = others[path]?.joins.first(where: { $0.point == id && $0.source != nil }), let source = next.source,
                  let move = self.move(next.instance), others[next.path ?? path]?.drawn.index(of: source) != nil
            else { break }
            (path, id, place) = (next.path ?? path, source, place.applying(move.inverted()))
        }
        guard let i = others[path]?.drawn.index(of: id) else { return }
        others[path]?.drawn.vertices[i].point = place
    }

    /// The same for a handle: `tangent` is in the frame's pixels.
    mutating func carry(_ handle: OtherHandle, to tangent: CGVector) {
        func back(_ tangent: CGVector, _ move: CGAffineTransform) -> CGVector { FreePath.Vertex(.zero, in: tangent).applying(move.inverted()).inTangent }
        var path = handle.path, spot = handle.spot, tangent = back(tangent, handle.move)
        for _ in 0..<1000 {
            guard let other = others[path] else { return }
            if let next = otherHandles(other.drawn, other.joins)[spot] {
                (path, spot, tangent) = (next.path, next.spot, back(tangent, next.move))
            } else if let next = handleImages(other.drawn, other.joins, toFrame: .identity)[spot] {
                (spot, tangent) = (next.source, next.origin(tangent))
            } else {
                break
            }
        }
        guard let drawn = others[path]?.drawn, drawn.vertices.indices.contains(spot.point) else { return }
        others[path]?.drawn = PathHandles.moving(tangent: spot.side, of: spot.point, in: drawn, to: tangent, keepsPair: drawn.kind(of: spot.point) == .ease)
    }

    /// The images on the cell's edges of the points the other paths that
    /// show have on one, but where `path`, `own`'s, has a point already.
    func otherEdgeImages(besides own: UUID?, _ path: FreePath, toFrame: CGAffineTransform) -> [EdgeImage] {
        let places = path.vertices.map { $0.point.applying(toFrame) }
        return others.filter { $0.key != own && $0.value.isShown }.sorted { $0.key.uuidString < $1.key.uuidString }.flatMap { id, other in
            edgeImages(of: other.joined, toFrame: .identity).filter { image in !places.contains { ($0 - image.place).length < 0.01 } }.map { image in
                var image = image
                image.path = id
                return image
            }
        }
    }
}

extension FreePath {
    func index(of id: UUID?) -> Int? { id.flatMap { id in vertices.firstIndex { $0.id == id } } }

    /// The sides of the stretch between two points next to one another that
    /// shape it, the way it is run along; nil for two that aren't.
    func sides(from: Int, to: Int) -> (TangentSide, TangentSide)? {
        let n = vertices.count
        if to == (from + 1) % n, closed || to > from { return (.out, .in) }
        if from == (to + 1) % n, closed || from > to { return (.in, .out) }
        return nil
    }
}

extension Effect {
    /// The IDs its path's points go by: their own, or for one nothing has
    /// been joined to yet those it gets with the first, the same each time
    /// it is asked.
    func pathPointIDs(count: Int) -> [UUID] {
        if let ids = control(.path)?.pointIDs, ids.count == count { return ids }
        return (0..<count).map { index in
            var bytes = id.uuid
            withUnsafeMutableBytes(of: &bytes) { bytes in
                let number = UInt32(index + 1)
                for i in 0..<4 { bytes[12 + i] ^= UInt8(truncatingIfNeeded: number >> (8 * (3 - i))) }
            }
            return UUID(uuid: bytes)
        }
    }
}

extension [Effect] {
    /// The paths of the stack at source time `time`, whole pieces being where
    /// their Joins put them, and where each is in the frame.
    func placedPaths(in plane: PatternPlane, anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> [(effect: Effect, path: FreePath, toFrame: CGAffineTransform)] {
        var stack = self
        for (index, kind, values) in heldPositions(in: plane, anchorPoint: anchorPoint, at: time, center: center) {
            stack[index].changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) }
        }
        return indices.compactMap { index in
            guard self[index].enabled, let control = self[index].control(.path),
                  let matrix = StackFolding.placement(after: index, effects: stack, anchorPoint: anchorPoint, at: time, center: center)
            else { return nil }
            var path = control.freePath(at: time)
            guard !path.isEmpty else { return nil }
            let ids = self[index].pathPointIDs(count: path.vertices.count)
            for i in path.vertices.indices { path.vertices[i].id = ids[i] }
            return (self[index], path, stack[index].pathToFrame(path, at: time, center: center).concatenating(matrix))
        }
    }

    /// The other paths its Joins go by.
    var joinedPathIDs: Set<UUID> { Set(flatMap(\.controls).flatMap(\.joins).compactMap(\.path)) }
}

extension PatternPlane {
    /// The plane with the paths of `stacks` in it at `local`, in the
    /// pattern's time; `isShown` says which of the clips show there.
    func with(_ stacks: [ClipStack], at local: CMTime, isShown: (UUID) -> Bool = { _ in true }) -> PatternPlane {
        guard !stacks.isEmpty else { return self }
        var plane = self
        for stack in stacks {
            guard let clipID = stack.clipID else { continue }
            let time = stack.sourceTime(atLocal: local)
            plane.put(stack.effects, of: clipID, anchorPoint: stack.anchorPoint, at: time, center: stack.center, isShown: isShown(clipID))
        }
        plane.settle()
        return plane
    }

    private mutating func put(_ effects: [Effect], of clipID: UUID, anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint, isShown: Bool) {
        for (effect, path, toFrame) in effects.placedPaths(in: self, anchorPoint: anchorPoint, at: time, center: center) {
            let drawn = path.applying(toFrame)
            others[effect.id] = OtherPath(
                clipID: clipID, drawn: drawn, joined: drawn, joins: effect.control(.path)?.joins ?? [], toFrame: toFrame, sourceTime: time,
                // One whose keyframes have points of their own has none that
                // is there throughout to be joined to.
                isShown: isShown && effect.control(.path)?.hasOwnPoints != true
            )
        }
    }

    /// The same with the paths of `clip` as it now is.
    fileprivate func replacing(_ clip: TimelineClip, at time: CMTime, center: CGPoint) -> PatternPlane {
        var plane = self
        let isShown = others.values.first { $0.clipID == clip.id }?.isShown ?? true
        plane.others = plane.others.filter { $0.value.clipID != clip.id }
        plane.put(clip.effects, of: clip.id, anchorPoint: clip.anchorPoint, at: time, center: center, isShown: isShown)
        return plane
    }
}

extension Timeline {
    /// The clips whose paths the Joins of `clip`'s go by, and theirs in turn;
    /// with nil, all with a path.
    func pathClips(for clip: TimelineClip?) -> [TimelineClip] {
        guard isPattern else { return [] }
        let clips = layers.flatMap(\.clips).filter { $0.effects.contains { $0.control(.path) != nil } }
        guard let clip else { return clips }
        var wanted = clip.effects.joinedPathIDs, found: [TimelineClip] = []
        while !wanted.isEmpty {
            let more = clips.filter { one in !found.contains { $0.id == one.id } && one.effects.contains { wanted.contains($0.id) } }
            guard !more.isEmpty else { break }
            found += more
            wanted = more.reduce(into: []) { $0.formUnion($1.effects.joinedPathIDs) }
        }
        return found
    }

    /// Points the Joins of a copy, whose clips and effects are in the order
    /// of `original`'s, at its own paths.
    mutating func renewJoins(from original: Timeline) {
        var ids: [UUID: UUID] = [:]
        for (old, new) in zip(original.layers.flatMap(\.clips), layers.flatMap(\.clips)) {
            for (old, new) in zip(old.effects, new.effects) { ids[old.id] = new.id }
        }
        for l in layers.indices {
            for c in layers[l].clips.indices where !layers[l].clips[c].effects.joinedPathIDs.isEmpty {
                for e in layers[l].clips[c].effects.indices {
                    for k in layers[l].clips[c].effects[e].controls.indices {
                        for j in layers[l].clips[c].effects[e].controls[k].joins.indices {
                            guard let path = layers[l].clips[c].effects[e].controls[k].joins[j].path else { continue }
                            layers[l].clips[c].effects[e].controls[k].joins[j].path = ids[path] ?? path
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Edits

extension HandleContext {
    /// This context once its clip is `edited`: the paths its Joins go by
    /// taken along by what the edit moved.
    func reaching(_ edited: TimelineClip) -> HandleContext {
        var context = self
        context.clip = edited
        guard let plane, !plane.others.isEmpty else { return context }
        context.plane = carried(plane, to: edited)
        return context
    }

    private func carried(_ before: PatternPlane, to edited: TimelineClip) -> PatternPlane {
        var plane = before.replacing(edited, at: sourceTime, center: center)
        for effect in edited.effects {
            guard let joins = effect.control(.path)?.joins, joins.contains(where: { $0.path != nil }), let now = plane.others[effect.id]?.drawn else { continue }
            let was = before.others[effect.id], old = Self.byID(was?.drawn)
            func isNew(_ join: PatternJoin) -> Bool { !(was?.joins.contains { $0.point == join.point && $0.path == join.path && $0.source == join.source } ?? false) }
            // What the edit moved, away from where the Join has it: a new
            // Join leaves the other's point, but has the handles as set.
            for join in joins where join.path != nil && !isNew(join) {
                guard let i = now.index(of: join.point), let place = before.place(join), let old = old[join.point],
                      (old.point - now.vertices[i].point).length > 1e-6, (place - now.vertices[i].point).length > 1e-6
                else { continue }
                plane.carry(join, to: now.vertices[i].point)
            }
            for (spot, handle) in before.otherHandles(now, joins).sorted(by: { ($0.key.point, $0.key.side == .in ? 0 : 1) < ($1.key.point, $1.key.side == .in ? 0 : 1) }) {
                guard let id = now.vertices[spot.point].id, let other = before.others[handle.path]?.joined else { continue }
                let image = FreePath.Vertex(.zero, in: other[handle.spot]).applying(handle.move).inTangent
                let isSet = joins.contains { $0.point == id && $0.path != nil && isNew($0) && $0.linksHandles }
                    || old[id].map { (spot.side == .in ? $0.inTangent : $0.outTangent).isApart(from: now[spot]) } ?? false
                guard isSet, image.isApart(from: now[spot]) else { continue }
                plane.carry(handle, to: now[spot])
            }
        }
        plane.settle()
        return plane
    }

    private static func byID(_ path: FreePath?) -> [UUID: FreePath.Vertex] {
        Dictionary((path?.vertices ?? []).compactMap { vertex in vertex.id.map { ($0, vertex) } }) { first, _ in first }
    }

    /// What `edited` takes along in the paths its Joins go by, its own
    /// among them.
    func carries(to edited: TimelineClip) -> [PathCarry] {
        guard let plane, !edited.effects.joinedPathIDs.isEmpty else { return [] }
        let after = carried(plane, to: edited), unmoved = plane.replacing(edited, at: sourceTime, center: center)
        let named = edited.effects.joinedPathIDs
        return after.others.sorted { $0.key.uuidString < $1.key.uuidString }.compactMap { id, other in
            guard let before = unmoved.others[id], before.drawn != other.drawn || named.contains(id),
                  abs(other.toFrame.a * other.toFrame.d - other.toFrame.b * other.toFrame.c) > 1e-12
            else { return nil }
            let back = other.toFrame.inverted()
            var moved: [Int: FreePath.Vertex] = [:]
            for i in other.drawn.vertices.indices where other.drawn.vertices[i] != before.drawn.vertices[i] {
                moved[i] = other.drawn.vertices[i].applying(back).settled
            }
            return PathCarry(clipID: other.clipID, effectID: id, sourceTime: other.sourceTime, vertices: moved, pointIDs: other.drawn.vertices.compactMap(\.id))
        }
    }
}

private extension CGVector {
    func isApart(from other: CGVector) -> Bool { hypot(dx - other.dx, dy - other.dy) > 1e-6 }
}

private extension FreePath.Vertex {
    /// Without what arithmetic adds.
    var settled: FreePath.Vertex {
        func whole(_ value: CGFloat) -> CGFloat { (value * 1e6).rounded() / 1e6 }
        return FreePath.Vertex(
            CGPoint(x: whole(point.x), y: whole(point.y)), in: CGVector(dx: whole(inTangent.dx), dy: whole(inTangent.dy)),
            out: CGVector(dx: whole(outTangent.dx), dy: whole(outTangent.dy)), id: id
        )
    }
}

extension EditingProject {
    /// Makes the clip of `context` into `edited`, with what its Joins take
    /// along in other paths. Where a method drives a control changed, what
    /// it starts from is moved instead, and it makes its keyframes again
    /// (`TimelineClip.draggedBases`).
    mutating func editHandledClip(_ context: HandleContext, to edited: TimelineClip, in timelineID: UUID, _ change: (inout TimelineClip) -> Void) {
        let bases = context.clip.draggedBases(to: edited, at: context.sourceTime)
        editHandledClip(context.clip.id, in: timelineID) { clip in
            change(&clip)
            for effect in context.clip.effects where bases[effect.id] != nil {
                // Its keyframes and its print of them, as they went
                // together, so that they don't pass for changed by hand.
                guard let target = effect.keyframing?.target, let number = context.clip.number(of: target),
                      let index = clip.effects.index(of: effect.id)
                else { continue }
                clip.setNumber(number, of: target)
                clip.effects[index].keyframing = effect.keyframing
            }
        }
        for (effectID, base) in bases { setKeyframingBase(base, ofEffect: effectID, onClip: context.clip.id, in: timelineID) }
        carry(context.carries(to: edited), in: timelineID)
    }

    mutating func carry(_ carries: [PathCarry], in timelineID: UUID) {
        for one in carries {
            guard let control = clipAndLayer(one.clipID, in: timelineID)?.clip.effects.first(where: { $0.id == one.effectID })?.control(.path),
                  !one.vertices.isEmpty || control.pointIDs != one.pointIDs
            else { continue }
            editEffect(one.effectID, ofClip: one.clipID, in: timelineID) { effect in
                effect.changeControl(.path) { control in
                    var path = control.freePath(at: one.sourceTime)
                    guard path.vertices.count == one.pointIDs.count else { return }
                    control.pointIDs = one.pointIDs
                    guard !one.vertices.isEmpty else { return }
                    for i in path.vertices.indices {
                        if let moved = one.vertices[i] { path.vertices[i] = moved }
                        path.vertices[i].id = one.pointIDs[i]
                    }
                    control.setPath(path, at: one.sourceTime)
                }
            }
        }
    }
}
