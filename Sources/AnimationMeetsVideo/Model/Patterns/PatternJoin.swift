import CoreGraphics
import CoreMedia
import Foundation

/// What holds a point of a path in a pattern to its layout
/// (docs/pattern-designer.md, "Joins"): it is its own image under one of the
/// layout's moves, so on a mirror line or at a turning point, or it is
/// another point's image. Kept by the path's control
/// (`EffectControl.joins`), which names its points by IDs of their own.
struct PatternJoin: Equatable, Sendable {
    /// The point held.
    var point: UUID
    /// The instance whose move holds it. It goes by the layout and not by
    /// numbers, so the line moves with the cell.
    var instance: PatternInstance
    /// The point it is the image of; nil for its own.
    var source: UUID?
    /// The path that point is of, by its effect; nil for the same one.
    var path: UUID?
    /// Whether its handles are its source's too, so that a curve runs on
    /// from one side of the cell to the other: set as the pen places a point
    /// where an edge's other one is.
    var linksHandles = false
}

/// Where a pattern's layout is at one moment, for the Joins of its art.
struct PatternPlane: Equatable, Sendable {
    var geometry: PatternGeometry
    /// The cell's Center, in the frame's pixels.
    var center: CGPoint
    /// The paths Joins may go by, by their effects (`PatternOtherPaths`).
    var others: [UUID: OtherPath] = [:]

    init(geometry: PatternGeometry, center: CGPoint) {
        self.geometry = geometry
        self.center = center
    }

    init(_ pattern: ResolvedPattern, frame: CGSize) {
        self.init(
            geometry: pattern.geometry, center: CGPoint(x: frame.width / 2 + pattern.center.x, y: frame.height / 2 + pattern.center.y)
        )
    }

    /// An instance's move in the frame's pixels; nil for one a layout of
    /// fewer moves doesn't have.
    func move(_ instance: PatternInstance) -> CGAffineTransform? {
        guard geometry.moves.indices.contains(instance.move) else { return nil }
        return CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(geometry.move(instance))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y))
    }

    // MARK: Placing

    /// `path` with its joined points where their Joins put them, by the
    /// shortest way from where it has them, and their handles. `toFrame` is from its
    /// coordinates to the frame's.
    func joining(_ path: FreePath, _ joins: [PatternJoin], toFrame: CGAffineTransform) -> FreePath {
        guard !joins.isEmpty, abs(toFrame.a * toFrame.d - toFrame.b * toFrame.c) > 1e-12 else { return path }
        let back = toFrame.inverted()
        let index = Self.index(path), byPoint = Dictionary(grouping: joins, by: \.point)
        func place(_ i: Int, _ passed: Set<Int>) -> CGPoint {
            let drawn = path.vertices[i].point.applying(toFrame)
            guard let id = path.vertices[i].id, let held = byPoint[id] else { return drawn }
            if let image = held.first(where: { $0.source != nil }) {
                if image.path != nil { return self.place(image) ?? drawn }
                guard let source = image.source.flatMap({ index[$0] }), source != i, !passed.contains(source), let move = move(image.instance)
                else { return drawn }
                return place(source, passed.union([i])).applying(move)
            }
            return PlaneSymmetry.joined(drawn, underEach: held.compactMap { move($0.instance) }) ?? drawn
        }
        var joined = path
        for id in byPoint.keys {
            guard let i = index[id] else { continue }
            joined.vertices[i].point = place(i, []).applying(back)
        }
        // Another path's handles first, which points of this one may have
        // from one another.
        var path = path
        for (spot, handle) in otherHandles(path, joins) {
            guard let other = others[handle.path]?.joined else { continue }
            path[spot] = FreePath.Vertex(.zero, in: other[handle.spot]).applying(handle.move.concatenating(back)).inTangent
            joined[spot] = path[spot]
        }
        let images = handleImages(path, joins, toFrame: toFrame)
        for spot in images.keys { joined[spot] = resolved(spot, in: path, images) }
        return joined
    }

    static func index(_ path: FreePath) -> [UUID: Int] {
        var index: [UUID: Int] = [:]
        for (i, vertex) in path.vertices.enumerated() { if let id = vertex.id { index[id] = i } }
        return index
    }

    // MARK: Finding

    /// The Joins that hold each of `points` (indices) where it now is, in
    /// `path` as drawn: at a turning point, on a mirror line, on two that
    /// cross, or on another point's image in a neighboring instance. Those
    /// already in `joins` are left out, as is one that would hold a point
    /// already held at a spot. `own` is the path's effect, whose points may
    /// be on those of another path too.
    func met(_ points: [Int], of path: FreePath, _ joins: [PatternJoin], toFrame: CGAffineTransform, own: UUID? = nil) -> [PatternMeeting] {
        // Within a hundredth of a pixel, as snapping counts it.
        let near = 0.01
        let index = Self.index(path)
        let places = path.vertices.map { $0.point.applying(toFrame) }
        let symmetries = geometry.symmetries()
        let neighbors = geometry.neighbors.compactMap { instance in move(instance).map { (instance, $0) } }
        var found: [PatternMeeting] = []
        /// What each point is worked out from, so that none goes round to
        /// itself.
        var sources: [Int: Int] = [:]
        for join in joins {
            if let i = index[join.point], let s = join.source.flatMap({ index[$0] }) { sources[i] = s }
        }
        func comes(_ point: Int, from other: Int) -> Bool {
            var next = sources[point], steps = 0
            while let at = next, steps <= path.vertices.count {
                if at == other { return true }
                next = sources[at]
                steps += 1
            }
            return false
        }
        for i in points where places.indices.contains(i) {
            var held = joins.filter { $0.point == path.vertices[i].id }
            // Held by another point, or at a spot, it has nowhere to go.
            guard !held.contains(where: { $0.source != nil }), held.count < 2 else { continue }
            func isSpot(_ joins: [PatternJoin]) -> Bool {
                joins.contains { join in
                    guard let move = geometry.moves.indices.contains(join.instance.move) ? geometry.move(join.instance) : nil else { return false }
                    if case .turn = PlaneSymmetry(move) { return true }
                    return false
                }
            }
            guard !isSpot(held) else { continue }
            func add(_ instance: PatternInstance) {
                held.append(PatternJoin(point: UUID(), instance: instance))
                found.append(PatternMeeting(point: i, instance: instance))
            }
            // A turning point first: where mirrors cross there is one, and
            // it holds by itself.
            if held.isEmpty, let turn = symmetries.first(where: {
                if case .turn(let center, _) = $0.symmetry { (center + CGVector(dx: self.center.x, dy: self.center.y) - places[i]).length < near } else { false }
            }) {
                add(turn.instance)
                continue
            }
            for (instance, symmetry) in symmetries {
                guard held.count < 2, case .mirror(let on, let direction) = symmetry, let move = move(instance),
                      !held.contains(where: { $0.instance == instance }) else { continue }
                let from = places[i] - CGPoint(x: on.x + center.x, y: on.y + center.y)
                guard abs(Double(from.dx * direction.dy - from.dy * direction.dx)) < near,
                      PlaneSymmetry.joined(places[i], underEach: held.compactMap { self.move($0.instance) } + [move]) != nil
                else { continue }
                add(instance)
            }
            guard held.isEmpty else { continue }
            search: for (instance, move) in neighbors {
                for j in places.indices where j != i && (places[j].applying(move) - places[i]).length < near && !comes(j, from: i)
                    && !self.comes(path.vertices[j].id, of: own ?? UUID(), from: path.vertices[i].id, of: own, joins) {
                    sources[i] = j
                    found.append(PatternMeeting(point: i, instance: instance, source: .own(j)))
                    break search
                }
            }
            guard own != nil, sources[i] == nil else { continue }
            search: for (instance, move) in neighbors {
                for (id, other) in others where id != own && other.isShown {
                    for vertex in other.joined.vertices where (vertex.point.applying(move) - places[i]).length < near {
                        guard let point = vertex.id, !self.comes(point, of: id, from: path.vertices[i].id, of: own, joins) else { continue }
                        found.append(PatternMeeting(point: i, instance: instance, source: .other(path: id, point: point)))
                        break search
                    }
                }
            }
        }
        return found
    }

    /// Where the source of point `index`'s image has to go for the image to
    /// be at `place` (the frame's pixels), and which point that is: itself
    /// for one that is no image.
    func source(of index: Int, at place: CGPoint, in path: FreePath, _ joins: [PatternJoin]) -> (index: Int, place: CGPoint) {
        let points = Self.index(path)
        var index = index, place = place
        for _ in path.vertices.indices {
            guard let id = path.vertices[index].id, let join = joins.first(where: { $0.point == id && $0.source != nil }),
                  let source = join.source.flatMap({ points[$0] }), let move = move(join.instance)
            else { break }
            index = source
            place = place.applying(move.inverted())
        }
        return (index, place)
    }
}

/// Where a point was found to be held (`PatternPlane.met`).
struct PatternMeeting: Equatable {
    /// Whose image it is on: another point of its path, or one of another.
    enum Source: Equatable {
        case own(Int)
        case other(path: UUID, point: UUID)
    }

    var point: Int
    var instance: PatternInstance
    /// Nil for its own image.
    var source: Source?
}

private extension Dictionary where Key == UUID {
    subscript(_ id: UUID?) -> Value? { id.flatMap { self[$0] } }
}

// MARK: - On the path's control

extension EffectControl {
    /// Whether point `index` is held by a Join.
    func isJoined(_ index: Int) -> Bool {
        pointIDs.indices.contains(index) && joins.contains { $0.point == pointIDs[index] }
    }

    /// Holds points as `PatternPlane.met` found them. Its points get their
    /// IDs with the first Join.
    /// `ids` are those they get where another path may know them by theirs
    /// (`Effect.pathPointIDs`).
    mutating func join(_ found: [PatternMeeting], count: Int, linkingHandles: Bool = false, ids: [UUID]? = nil) {
        // Joins go by one list of points for every keyframe.
        guard kind.isPath, !found.isEmpty, !hasOwnPoints else { return }
        if pointIDs.count != count {
            pointIDs = ids.flatMap { $0.count == count ? $0 : nil } ?? (0..<count).map { _ in UUID() }
            joins = []
        }
        for one in found where pointIDs.indices.contains(one.point) {
            var join = PatternJoin(point: pointIDs[one.point], instance: one.instance, linksHandles: linkingHandles && one.source != nil)
            switch one.source {
            case .own(let index):
                guard pointIDs.indices.contains(index) else { continue }
                join.source = pointIDs[index]
            case .other(let path, let point):
                (join.path, join.source) = (path, point)
            case nil: break
            }
            joins.append(join)
        }
    }

    /// Releases points from their Joins; all of them without `indices`.
    /// They stay where their keyframes have them. Points that are the image
    /// of one released stay its image, and the points keep their IDs, which
    /// another path's Joins may go by.
    mutating func releaseJoins(of indices: Set<Int>? = nil) {
        guard let indices else {
            joins = []
            return
        }
        let released = Set(indices.filter(pointIDs.indices.contains).map { pointIDs[$0] })
        joins.removeAll { released.contains($0.point) }
    }

    /// Takes the points' IDs from `path`, an edit of this control's, and lets
    /// go of the Joins whose points have gone. A new point gets an ID.
    mutating func followPoints(of path: FreePath) {
        guard !pointIDs.isEmpty else { return }
        let count = path.vertices.count
        if path.vertices.allSatisfy({ $0.id == nil }) {
            // Set from outside, by numbers alone: point for point while
            // there are as many.
            if pointIDs.count != count, !number.isAnimated {
                releaseJoins()
                pointIDs = []
            }
            return
        }
        let kept = Set(path.vertices.compactMap(\.id))
        pointIDs = path.vertices.indices.map { index in
            if let id = path.vertices[index].id { return id }
            // Added to this control already, by an edit of the same path.
            if pointIDs.count == count, !kept.contains(pointIDs[index]) { return pointIDs[index] }
            return UUID()
        }
        let all = Set(pointIDs)
        joins.removeAll { join in !all.contains(join.point) || join.path == nil && join.source.map { !all.contains($0) } ?? false }
    }
}

extension Effect {
    /// Whether a Join holds a point of its path, or its Position.
    var hasJoins: Bool { controls.contains { !$0.joins.isEmpty || !$0.holds.isEmpty } }

    /// Without its Joins, as a copy starts.
    func withoutJoins() -> Effect {
        guard hasJoins || controls.contains(where: { !$0.pointIDs.isEmpty }) else { return self }
        var copy = self
        for index in copy.controls.indices {
            copy.controls[index].releaseJoins()
            copy.controls[index].pointIDs = []
        }
        copy.releaseHolds()
        return copy
    }

    /// The middle of the frame its path's points are measured from, with a
    /// Path's own Position.
    func pathOrigin(at time: CMTime, center: CGPoint) -> CGPoint {
        guard kind == .path, let position = control(.shapePosition), position.enabled else { return center }
        let values = position.values(at: time)
        return values.count == 2 ? CGPoint(x: center.x + values[0], y: center.y + values[1]) : center
    }

    /// From the coordinates of `path`, its own at `time`, to the frame's
    /// where the effect is: what a Path Mask's Position, Scale and Rotation
    /// make of it, and where its points are measured from.
    func pathToFrame(_ path: FreePath, at time: CMTime, center: CGPoint) -> CGAffineTransform {
        let origin = pathOrigin(at: time, center: center), placement = maskPlacement(at: time)
        let whole = placement.isIdentity ? CGAffineTransform.identity : placement.transform(about: path.middle)
        return whole.concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
    }
}

extension [Effect] {
    /// The stack at source time `time` with every joined point where its
    /// Join puts it: after its keyframes, and after what the stack below
    /// makes of where they are.
    func joined(in plane: PatternPlane, anchorPoint: AnimatedValue<Vector2>, at time: CMTime, center: CGPoint) -> [Effect] {
        var effects = self
        // Whole pieces first: they take their paths' points along.
        for (index, kind, values) in heldPositions(in: plane, anchorPoint: anchorPoint, at: time, center: center) {
            effects[index].changeControl(kind) { $0.number = AnimatedValue(ComponentValue(values: values)) }
        }
        let stack = effects
        for index in indices where self[index].enabled && self[index].control(.path)?.joins.isEmpty == false {
            guard let control = self[index].control(.path),
                  let matrix = StackFolding.placement(after: index, effects: stack, anchorPoint: anchorPoint, at: time, center: center)
            else { continue }
            let drawn = control.freePath(at: time), placement = stack[index].maskPlacement(at: time)
            let toFrame = stack[index].pathToFrame(drawn, at: time, center: center).concatenating(matrix)
            let path = placement.settled(plane.joining(drawn, control.joins, toFrame: toFrame), from: placement.isIdentity ? .zero : drawn.middle)
            effects[index].changeControl(.path) { $0.number = AnimatedValue(ComponentValue(values: path.values)) }
        }
        return effects
    }
}

extension TimelineClip {
    var joinCount: Int { effects.flatMap(\.controls).reduce(0) { $0 + $1.joins.count + $1.holds.count } }
}

extension Timeline {
    /// Where a pattern's layout is at `time`, its cell `followed` where it
    /// follows the art, with every path of its art; nil for a plain
    /// timeline.
    func patternPlane(at time: CMTime, followed: PatternCell? = nil) -> PatternPlane? {
        guard var resolved = pattern?.resolved(at: time) else { return nil }
        if resolved.followsArt, let followed { resolved.cell = followed }
        let shown = Set(layers.flatMap { layer in
            layer.clips.filter { layer.plays($0) && time >= $0.startOffset && time < $0.endOffset }.map(\.id)
        })
        let center = CGPoint(x: frameSize.width / 2, y: frameSize.height / 2)
        return PatternPlane(resolved, frame: frameSize).with(
            pathClips(for: nil).map { ClipStack(clip: $0, center: center, shift: .zero, frameDuration: frameDuration) }, at: time, isShown: shown.contains
        )
    }

    /// How many points and pieces of its art are held by a Join.
    var joinedPointCount: Int {
        layers.flatMap(\.clips).flatMap(\.effects).flatMap(\.controls).reduce(0) { $0 + Set($1.joins.map(\.point)).count + ($1.holds.isEmpty ? 0 : 1) }
    }

    /// Whether any art that shows is without a Join, for Follow Art and Fit
    /// Cell to Art to go by.
    var hasUnjoinedArt: Bool {
        layers.contains { layer in
            layer.kind == .video && !layer.isAdjustment && layer.clips.contains { clip in layer.plays(clip) && !clip.effects.contains(where: \.hasJoins) }
        }
    }

    /// Lets go of every Join: its layout has changed, and its lines with it.
    mutating func releaseJoins() {
        for l in layers.indices {
            for c in layers[l].clips.indices where layers[l].clips[c].effects.contains(where: \.hasJoins) {
                layers[l].clips[c].effects = layers[l].clips[c].effects.map { $0.withoutJoins() }
            }
        }
    }
}
