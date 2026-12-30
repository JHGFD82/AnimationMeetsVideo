import CoreGraphics
import CoreMedia
import Foundation

// A path's keyframes, which may have different points each (see
// docs/mask-path-keyframes.md): how they are set, drawn afresh, and given and
// rid of points, so that they blend between.
//
// A path held to a pattern's layout is left out of it: its Joins, and those of
// other paths, go by one list of points for every keyframe
// (`EffectControl.pointIDs`).

extension EffectControl {
    /// Whether its keyframes can have points of their own.
    var canDifferByKeyframe: Bool { kind.isPath && isAnimated && pointIDs.isEmpty }

    /// Whether a keyframe's points go to its neighbors' by anything but their
    /// numbers.
    var hasOwnPoints: Bool { kind.isPath && number.keyframes.contains { $0.value.points != nil } }

    private var isNamed: Bool { number.keyframes.allSatisfy { $0.value.points?.ids.isEmpty == false || $0.value.values.isEmpty } }

    // MARK: Whose is whose

    /// Gives every point of every keyframe an ID, the same as the one before
    /// has for the point it goes to now, so that from here on each can be told
    /// apart whatever is added, removed or moved.
    mutating func namePoints() {
        guard canDifferByKeyframe, !isNamed else { return }
        holdJumps()
        var last: (value: ComponentValue, path: FreePath)?
        let closed = closed
        number.mapKeyframes { keyframe in
            var path = FreePath(keyframe.value, closed: closed)
            if !path.isNamed {
                if let last, !last.path.isEmpty {
                    if PathBlend.goesByNumber(ComponentValue(values: last.value.values), keyframe.value) {
                        for index in path.vertices.indices { path.vertices[index].id = last.path.vertices[index].id }
                    } else {
                        path = PathMatcher.matched(path, to: last.path)
                    }
                } else {
                    path.nameAll()
                }
            }
            last = (keyframe.value, path)
            return ComponentValue(path: path)
        }
    }

    /// Holds each keyframe whose path jumped to the next, for want of as many
    /// points, as every path did once: as it looked, until the hold is let go
    /// and the two blend. With `turning`, for a path only filled, one drawn the
    /// other way round is turned to go as the one before, and those that go on
    /// from it by number with it.
    mutating func holdJumps(turning: Bool = false) {
        guard canDifferByKeyframe else { return }
        let keyframes = number.keyframes, closed = closed
        var before: ComponentValue?, turned = false, jumps: [CMTime] = [], times: [CMTime] = []
        number.mapKeyframes { keyframe in
            var value = keyframe.value
            defer {
                before = value
                times.append(keyframe.time)
            }
            guard let last = before, value.points == nil else {
                turned = false
                return value
            }
            let path = FreePath(value, closed: closed)
            if last.values.count == value.values.count {
                if turned { value.values = PenTool.reversed(path).values }
            } else {
                if let time = times.last { jumps.append(time) }
                let like = PathMatcher.oriented(path, like: FreePath(last, closed: closed))
                turned = turning && like != path
                if turned { value.values = like.values }
                value.points = PathPoints(closed: closed)
            }
            return value
        }
        for keyframe in keyframes where !keyframe.hold && jumps.contains(keyframe.time) { number.toggleHold(at: keyframe.time) }
    }

    // MARK: Setting it

    /// Sets the path at `time` (a keyframe when animated), and whether it is
    /// closed: an edit of the path there, whose points stay the ones they are.
    /// Adding a point goes through `addPoint`, and removing one through
    /// `removePoints`. With another number of points it is another drawing
    /// (`redrawPath`).
    mutating func setPath(_ path: FreePath, at time: CMTime) {
        guard kind.isPath else { return }
        guard canDifferByKeyframe else {
            number.set(ComponentValue(values: path.values), at: time)
            closed = path.closed
            followPoints(of: path)
            return
        }
        guard hasOwnPoints else {
            guard number.keyframes.allSatisfy({ $0.time == time || $0.value.values.count == path.values.count }) else { return redrawPath(path, at: time) }
            number.set(ComponentValue(values: path.values), at: time)
            closed = path.closed
            return
        }
        var path = path
        if path.vertices.allSatisfy({ $0.id == nil }) {
            guard number.value(at: time).values.count == path.values.count else { return redrawPath(path, at: time) }
            namePoints()
            // Named, they are in the order they were read in.
            let ids = number.value(at: time).points?.ids ?? []
            if ids.count == path.vertices.count {
                for index in path.vertices.indices { path.vertices[index].id = ids[index] }
            }
        }
        path.nameAll()
        closed = path.closed
        number.set(ComponentValue(path: path), at: time)
    }

    /// Sets the path at `time` to one drawn afresh, a trace or a lasso, which
    /// shares no points with the ones before: they are matched to the keyframe
    /// before it (or after the first) by shape (`PathMatcher`).
    mutating func redrawPath(_ path: FreePath, at time: CMTime) {
        guard kind.isPath else { return }
        var path = path
        for index in path.vertices.indices { path.vertices[index].id = nil }
        guard canDifferByKeyframe, let beside = number.keyframes.last(where: { $0.time < time }) ?? number.keyframes.first(where: { $0.time > time }) else {
            guard canDifferByKeyframe else { return setPath(path, at: time) }
            number.set(ComponentValue(values: path.values), at: time)
            closed = path.closed
            return
        }
        let other = FreePath(beside.value, closed: path.closed)
        path = PathMatcher.oriented(path, like: other)
        let isNamed = hasOwnPoints && isNamed
        closed = path.closed
        if isNamed {
            number.set(ComponentValue(path: PathMatcher.matched(path, to: other)), at: time)
        } else {
            // Worked out where it blends, if it ever does: a mask traced
            // drawing by drawing holds each.
            number.set(ComponentValue(values: path.values, points: PathPoints(closed: path.closed)), at: time)
            // Nor do the next one's go by the numbers of what was here.
            guard let next = number.keyframes.first(where: { $0.time > time }), next.value.points == nil else { return }
            number.set(ComponentValue(values: next.value.values, points: PathPoints(closed: path.closed)), at: next.time)
        }
    }

    // MARK: Points

    /// Adds a point `t` of the way along stretch `segment` of the path at
    /// `time`, and one in the same place on the outline of every keyframe, so
    /// that none changes shape and it is there to move at each. Returns its
    /// index at `time`.
    @discardableResult
    mutating func addPoint(onSegment segment: Int, at t: Double, time: CMTime) -> Int? {
        guard hasOwnPoints else {
            var at: Int?
            mapPath { at = $0.split(segment: segment, at: t) ?? at }
            return at
        }
        namePoints()
        var shown = freePath(at: time)
        guard let at = shown.split(segment: segment, at: t) else { return nil }
        let id = UUID(), closed = closed
        shown.vertices[at].id = id
        number.mapKeyframes { keyframe in
            if keyframe.time == time { return ComponentValue(path: shown) }
            var path = FreePath(keyframe.value, closed: closed)
            guard let place = PathBlend.places(of: shown, on: path)[at], let made = path.split(segment: place.segment, at: place.t) else { return keyframe.value }
            path.vertices[made].id = id
            return ComponentValue(path: path)
        }
        return at
    }

    /// Removes the points `indices` of the path at `time`: from the keyframe
    /// there, made if there is none, so the others stay as they are drawn; or
    /// with `everywhere` from all of them. False, and nothing done, when that
    /// would leave the keyframe fewer than two.
    @discardableResult
    mutating func removePoints(_ indices: Set<Int>, at time: CMTime, everywhere: Bool = false) -> Bool {
        guard kind.isPath else { return false }
        let isOnly = number.keyframes.count == 1 && number.keyframes[0].time == time
        guard canDifferByKeyframe, !isOnly else {
            mapPath { path in for index in indices.sorted(by: >) { path.remove(index) } }
            return true
        }
        if everywhere, !hasOwnPoints {
            mapPath { path in for index in indices.sorted(by: >) { path.remove(index) } }
            return true
        }
        let named = named()
        var shown = named.freePath(at: time)
        let going = Set(indices.filter(shown.vertices.indices.contains).compactMap { shown.vertices[$0].id })
        guard everywhere else {
            guard shown.vertices.count - going.count >= 2 else { return false }
            self = named
            shown.vertices.removeAll { $0.id.map(going.contains) ?? false }
            number.set(ComponentValue(path: shown), at: time)
            return true
        }
        self = named
        let closed = closed
        number.mapKeyframes { keyframe in
            var path = FreePath(keyframe.value, closed: closed)
            path.vertices.removeAll { $0.id.map(going.contains) ?? false }
            return ComponentValue(path: path)
        }
        if number.keyframes.allSatisfy({ $0.value.values.count < 2 * FreePath.numbersPerVertex }) { self.closed = false }
        return true
    }

    private func named() -> EffectControl {
        var copy = self
        copy.namePoints()
        return copy
    }

    /// Changes the path of every keyframe, and the single value, alike, for
    /// what each does to the same points: those at `indices` of the path at
    /// `time`. A keyframe without one of them gets it first, on its outline.
    mutating func mapPath(points indices: Set<Int>, at time: CMTime, _ change: (inout FreePath, Set<Int>) -> Void) {
        guard hasOwnPoints else { return mapPath { change(&$0, indices) } }
        namePoints()
        let shown = freePath(at: time)
        let ids = Set(indices.filter(shown.vertices.indices.contains).compactMap { shown.vertices[$0].id })
        shareAllPoints()
        mapPath { path in
            change(&path, Set(path.vertices.indices.filter { path.vertices[$0].id.map(ids.contains) ?? false }))
        }
    }

    /// Gives every keyframe the points any of them has, on its outline.
    private mutating func shareAllPoints() {
        let paths = number.keyframes.map { FreePath($0.value, closed: closed) }.filter { $0.vertices.count >= 2 }
        guard var all = paths.first else { return }
        for path in paths.dropFirst() { if let pair = PathBlend(all, path) { all = pair.from } }
        let closed = closed
        number.mapKeyframes { keyframe in
            PathBlend(all, FreePath(keyframe.value, closed: closed)).map { ComponentValue(path: $0.to) } ?? keyframe.value
        }
    }

    // MARK: Matches

    /// Where the points of the keyframe at `time` go on the one before it;
    /// nil without a keyframe there or one before it to go to.
    func matches(at time: CMTime) -> PathMatches? {
        guard kind.isPath, let at = number.keyframes.firstIndex(where: { $0.time == time }), at > 0 else { return nil }
        let before = number.keyframes[at - 1].value, now = number.keyframes[at].value
        if PathBlend.goesByNumber(before, now) {
            let first = FreePath(before, closed: closed), second = FreePath(now, closed: closed)
            guard !first.isEmpty else { return nil }
            return PathMatches(before: first, path: second, matches: first.vertices.enumerated().map { PathMatches.Match(place: $1.point, point: $0) })
        }
        guard let named = PathBlend.named(before, now) else { return nil }
        let pairs = Dictionary(PathBlend.sharedPoints(named.to, named.from).map { ($0.a, $0.b) }) { first, _ in first }
        let places = PathBlend.places(of: named.to, on: named.from)
        let matches = named.to.vertices.indices.map { index in
            if let point = pairs[index] { return PathMatches.Match(place: named.from.vertices[point].point, point: point) }
            if let place = places[index] { return PathMatches.Match(place: named.from.point(at: place), point: nil) }
            // Past the end of an open one.
            let end = (pairs.keys.min() ?? 0) > index ? named.from.vertices.first : named.from.vertices.last
            return PathMatches.Match(place: end?.point ?? .zero, point: nil)
        }
        return PathMatches(before: named.from, path: named.to, matches: matches)
    }

    /// Pairs point `index` of the keyframe at `time` with point `other` of the
    /// one before it, and matches the rest again round it and the points
    /// `pins`, paired by hand before; one of those that would cross the new
    /// pair is let go. The keyframes after it go on from it as they did.
    /// Returns the point's ID, for the next one's `pins`; nil where there is
    /// nothing to pair.
    mutating func pairPoint(_ index: Int, with other: Int, at time: CMTime, keeping pins: Set<UUID> = []) -> UUID? {
        guard canDifferByKeyframe, let at = number.keyframes.firstIndex(where: { $0.time == time }), at > 0 else { return nil }
        let named = named()
        let before = FreePath(named.number.keyframes[at - 1].value, closed: closed), now = FreePath(named.number.keyframes[at].value, closed: closed)
        guard now.vertices.indices.contains(index), before.vertices.indices.contains(other), let id = before.vertices[other].id else { return nil }
        var held = [index: other]
        for (own, vertex) in now.vertices.enumerated() where own != index {
            guard let pin = vertex.id, pins.contains(pin), let to = before.vertices.firstIndex(where: { $0.id == pin }), to != other else { continue }
            var more = held
            more[own] = to
            if PathMatches.keepsOrder(more, closed: closed) { held = more }
        }
        let matched = PathMatcher.matched(now, to: before, keeping: held)
        // Its points take the names of those they go to, and the keyframes
        // after it with them.
        let earlier = Set(before.vertices.compactMap(\.id))
        var path = now, names: [UUID: UUID] = [:]
        for own in now.vertices.indices {
            guard let was = now.vertices[own].id, let new = matched.vertices[own].id else { return nil }
            let name = earlier.contains(new) ? new : earlier.contains(was) ? UUID() : was
            path.vertices[own].id = name
            names[was] = name
        }
        let taken = Set(names.values)
        var freed: [UUID: UUID] = [:]
        self = named
        let closed = closed
        number.mapKeyframes { keyframe in
            guard keyframe.time >= time else { return keyframe.value }
            if keyframe.time == time { return ComponentValue(path: path) }
            var later = FreePath(keyframe.value, closed: closed)
            for own in later.vertices.indices {
                guard let was = later.vertices[own].id else { continue }
                if let name = names[was] {
                    later.vertices[own].id = name
                } else if taken.contains(was) {
                    let name = freed[was] ?? UUID()
                    freed[was] = name
                    later.vertices[own].id = name
                }
            }
            return ComponentValue(path: later)
        }
        return id
    }
}

/// A keyframe's points and where each goes on the keyframe before
/// (`EffectControl.matches`), for the viewer to draw.
struct PathMatches: Equatable {
    struct Match: Equatable {
        /// In the path's own coordinates.
        var place: CGPoint
        /// The point of the one before it is paired with; nil for a place on
        /// its outline.
        var point: Int?
    }

    var before: FreePath
    var path: FreePath
    /// One for each of `path`'s points.
    var matches: [Match]

    /// Whether pairs, by the points of one path, go the same way round the
    /// other.
    static func keepsOrder(_ pairs: [Int: Int], closed: Bool) -> Bool {
        let others = pairs.sorted { $0.key < $1.key }.map(\.value)
        guard Set(others).count == others.count, let first = others.first, let last = others.last else { return pairs.isEmpty }
        let falls = zip(others, others.dropFirst()).filter { $0 > $1 }.count
        return closed ? falls + (last > first ? 1 : 0) <= 1 || others.count < 3 : falls == 0
    }

    /// The match whose place, as `toView` has it, is nearest `location` and
    /// within `reach` of it.
    func match(at location: CGPoint, reach: Double, toView: (CGPoint) -> CGPoint) -> Int? {
        Self.nearest(matches.map(\.place), to: location, reach: reach, toView: toView)
    }

    /// The point of the one before nearest `location`, within `reach` of it.
    func pointBefore(at location: CGPoint, reach: Double, toView: (CGPoint) -> CGPoint) -> Int? {
        Self.nearest(before.vertices.map(\.point), to: location, reach: reach, toView: toView)
    }

    private static func nearest(_ places: [CGPoint], to location: CGPoint, reach: Double, toView: (CGPoint) -> CGPoint) -> Int? {
        places.enumerated().map { (index: $0, apart: (toView($1) - location).length) }.filter { $0.apart <= reach }.min { $0.apart < $1.apart }?.index
    }

    /// The point of the one before that point `index` would be paired with
    /// next, that many points along: from its own, or from the nearest to its
    /// place when it has none.
    func neighbor(of index: Int, by step: Int) -> Int? {
        guard matches.indices.contains(index), !before.isEmpty else { return nil }
        let n = before.vertices.count
        guard let point = matches[index].point else {
            let place = matches[index].place
            return before.vertices.indices.min { (before.vertices[$0].point - place).length < (before.vertices[$1].point - place).length }
        }
        let next = point + step
        if before.closed { return (next % n + n) % n }
        return before.vertices.indices.contains(next) ? next : nil
    }
}

extension FreePath {
    /// Where `place` is.
    func point(at place: PathPlace) -> CGPoint {
        let (start, _, _, end) = segment(place.segment)
        return isStraight(place.segment) ? Self.lerp(start, end, place.t) : point(onSegment: place.segment, at: place.t)
    }
}
