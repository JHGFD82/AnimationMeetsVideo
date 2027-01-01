import CoreGraphics
import Foundation
import os

/// Which point of its path each of a keyframe's points is (see
/// docs/mask-path-keyframes.md). A path's keyframes have as many points each
/// as they need: between two of them a point goes to the one with its ID, and
/// one the other keyframe doesn't have goes to its counterpart, a place on
/// the other's outline (`PathBlend`).
///
/// A keyframe without any (`ComponentValue.points` nil) is gone to point for
/// point, by number, as every one was before.
struct PathPoints: Hashable, Sendable {
    /// One for each point; none for a shape drawn afresh whose points nothing
    /// has asked for yet, which are then matched by shape (`PathMatcher`) to
    /// those of the keyframe before.
    var ids: [UUID] = []
    /// Whether the path is closed, as its control says.
    var closed: Bool
}

/// Two keyframes of a path with a point each for every point of either, so
/// that they blend number by number. Both keep the outline they had.
struct PathBlend: Sendable {
    var from: FreePath
    var to: FreePath

    /// The numbers and the points `fraction` of the way between two
    /// keyframes' values of a path, at least one of which says which its
    /// points are.
    static func blend(_ from: ComponentValue, _ to: ComponentValue, fraction: Double) -> ComponentValue {
        // At a keyframe, only the points it has.
        if fraction == 0 { return from }
        if fraction == 1 { return to }
        if from.points == to.points, let points = from.points, !points.ids.isEmpty, from.values.count == to.values.count {
            return ComponentValue(values: FreePath.blend(from.values, to.values, fraction: fraction), points: points)
        }
        if goesByNumber(from, to) { return ComponentValue(values: FreePath.blend(from.values, to.values, fraction: fraction)) }
        guard let pair = PathBlendCache.shared.pair(from, to) else { return fraction < 1 ? from : to }
        // Points matched by shape have no IDs to keep.
        let closed = pair.from.closed
        let isNamed = from.points?.ids.isEmpty == false && to.points?.ids.isEmpty == false
        return ComponentValue(
            values: FreePath.blend(pair.from.values, pair.to.values, fraction: fraction),
            points: PathPoints(ids: isNamed ? pair.from.vertices.compactMap(\.id) : [], closed: closed)
        )
    }

    /// Whether the points of one keyframe go to the next's by their numbers.
    static func goesByNumber(_ from: ComponentValue, _ to: ComponentValue) -> Bool {
        to.points == nil && from.points?.ids.isEmpty ?? true && from.values.count == to.values.count
    }

    /// `from` and `to` as they blend; nil for a path with nothing to match.
    fileprivate static func pair(_ from: ComponentValue, _ to: ComponentValue) -> PathBlend? {
        guard let paths = named(from, to) else { return nil }
        return PathBlend(paths.from, paths.to)
    }

    /// The two paths with the IDs they are matched by: their own, or those
    /// `PathMatcher` gives where either has none.
    static func named(_ from: ComponentValue, _ to: ComponentValue) -> (from: FreePath, to: FreePath)? {
        let closed = from.points?.closed ?? to.points?.closed ?? false
        var a = FreePath(from, closed: closed), b = FreePath(to, closed: closed)
        guard a.vertices.count >= 2, b.vertices.count >= 2 else { return nil }
        if !a.isNamed || !b.isNamed {
            if b.isNamed {
                a = PathMatcher.matched(a, to: b)
            } else {
                if !a.isNamed { a.nameAll() }
                b = PathMatcher.matched(b, to: a)
            }
        }
        return (a, b)
    }

    /// Two paths whose points have IDs; nil when either is no more than a
    /// point.
    init?(_ a: FreePath, _ b: FreePath) {
        guard let merged = Self.merge(a, b) else { return nil }
        (from, to) = (merged.a, merged.b)
    }

    /// Where on `path` the counterparts of the points of `other` are that it
    /// doesn't have itself, by their index; without those past the ends of an
    /// open one.
    static func places(of other: FreePath, on path: FreePath) -> [Int: PathPlace] {
        merge(other, path)?.placesOnB ?? [:]
    }

    // MARK: Working it out

    private static func merge(_ a: FreePath, _ b: FreePath) -> (a: FreePath, b: FreePath, placesOnB: [Int: PathPlace])? {
        guard a.vertices.count >= 2, b.vertices.count >= 2 else { return nil }
        var pairs = sharedPoints(a, b)
        if a.closed {
            if pairs.isEmpty { pairs = [nearestPoints(a, b)] }
        } else {
            // The ends of an open path are each other's.
            if pairs.first.map({ $0.a > 0 && $0.b > 0 }) ?? true { pairs.insert((0, 0), at: 0) }
            let lastA = a.vertices.count - 1, lastB = b.vertices.count - 1
            if let last = pairs.last, last.a < lastA, last.b < lastB { pairs.append((lastA, lastB)) }
        }
        var first = Side(a), second = Side(b)
        var ids: [UUID?] = []
        /// An end of an open path that the other goes on past: what is past
        /// it comes out of the end.
        func past(_ side: inout Side, at index: Int, _ other: inout Side, _ range: Range<Int>, leading: Bool) {
            for k in range {
                side.made.append(.new(FreePath.Vertex(side.path.vertices[index].point)))
                other.made.append(.own(k))
                ids.append(other.path.vertices[k].id)
            }
            // Its own tangent that way shaped nothing, and is to go on
            // shaping nothing.
            guard !range.isEmpty else { return }
            if leading { side.path.vertices[index].inTangent = .zero } else { side.path.vertices[index].outTangent = .zero }
        }
        if !a.closed, let start = pairs.first {
            past(&first, at: start.a, &second, 0..<start.b, leading: true)
            past(&second, at: start.b, &first, 0..<start.a, leading: true)
        }
        for (number, pair) in pairs.enumerated() {
            first.made.append(.own(pair.a))
            second.made.append(.own(pair.b))
            ids.append(a.vertices[pair.a].id)
            guard a.closed || number + 1 < pairs.count else { break }
            let next = pairs[(number + 1) % pairs.count]
            // One pair alone has the whole way round between it and itself.
            let whole = pairs.count == 1
            ids += stretch(
                &first, from: pair.a, segments: whole ? a.vertices.count : (next.a - pair.a + a.vertices.count) % a.vertices.count,
                &second, from: pair.b, segments: whole ? b.vertices.count : (next.b - pair.b + b.vertices.count) % b.vertices.count
            )
        }
        if !a.closed, let end = pairs.last {
            past(&first, at: end.a, &second, (end.b + 1)..<max(end.b + 1, b.vertices.count), leading: false)
            past(&second, at: end.b, &first, (end.a + 1)..<max(end.a + 1, a.vertices.count), leading: false)
        }
        var one = first.result(ids), two = second.result(ids)
        // It begins where the first does, so a point keeps its number.
        if a.closed, let start = first.made.firstIndex(where: { $0.own == 0 }), start > 0 {
            one.vertices = Array(one.vertices[start...] + one.vertices[..<start])
            two.vertices = Array(two.vertices[start...] + two.vertices[..<start])
        }
        return (one, two, second.places)
    }

    /// One of the two being merged: its points so far, its own and the
    /// counterparts made.
    private struct Side {
        enum Made {
            case own(Int)
            case new(FreePath.Vertex)

            var own: Int? { if case .own(let index) = self { index } else { nil } }
        }

        /// Its own points, their tangents shortened where it was split.
        var path: FreePath
        var made: [Made] = []
        /// Where it was split for each of the other's points.
        var places: [Int: PathPlace] = [:]

        init(_ path: FreePath) { self.path = path }

        func result(_ ids: [UUID?]) -> FreePath {
            FreePath(vertices: zip(made, ids).map { made, id in
                var vertex = switch made {
                case .own(let index): path.vertices[index]
                case .new(let vertex): vertex
                }
                vertex.id = id
                return vertex
            }, closed: path.closed)
        }
    }

    /// The points between two that both have: those of either, in the order
    /// of how far along between the two they are, each with its counterpart
    /// as far along the other. Returns their IDs.
    private static func stretch(_ a: inout Side, from startA: Int, segments countA: Int, _ b: inout Side, from startB: Int, segments countB: Int) -> [UUID?] {
        guard countA > 1 || countB > 1 else { return [] }
        let alongA = PathLengths(a.path, from: startA, segments: countA), alongB = PathLengths(b.path, from: startB, segments: countB)
        // Both in order as they are, so that merging them keeps each's own.
        var order: [(isA: Bool, step: Int)] = [], i = 1, j = 1
        while i < countA || j < countB {
            let takesA = j >= countB || i < countA && alongA.fraction(i) <= alongB.fraction(j)
            order.append((takesA, takesA ? i : j))
            if takesA { i += 1 } else { j += 1 }
        }
        let madeA = split(&a, from: startA, alongA, order.map { $0.isA ? .own($0.step) : .at(alongB.fraction($0.step), of: nil) })
        let nb = b.path.vertices.count, na = a.path.vertices.count
        let madeB = split(&b, from: startB, alongB, order.map { $0.isA ? .at(alongA.fraction($0.step), of: (startA + $0.step) % na) : .own($0.step) })
        a.made += madeA
        b.made += madeB
        return order.map { $0.isA ? a.path.vertices[(startA + $0.step) % na].id : b.path.vertices[(startB + $0.step) % nb].id }
    }

    private enum Stop {
        /// Its own point, that many stretches on.
        case own(Int)
        /// A counterpart, that part of the way along, of the other's point.
        case at(Double, of: Int?)
    }

    /// Splits a side's stretches at `stops`, in order.
    private static func split(_ side: inout Side, from start: Int, _ along: PathLengths, _ stops: [Stop]) -> [Side.Made] {
        let n = side.path.vertices.count
        var made: [Side.Made] = [], step = 0, waiting: [(fraction: Double, of: Int?)] = []
        func flush(_ side: inout Side) {
            guard !waiting.isEmpty else { return }
            let segment = (start + step) % n
            let ts = waiting.map { along.t(at: $0.fraction, onStep: step) }
            made += side.path.splitting(segment: segment, at: ts).map { .new($0) }
            for (one, t) in zip(waiting, ts) { if let index = one.of { side.places[index] = PathPlace(segment: segment, t: t) } }
            waiting = []
        }
        for stop in stops {
            switch stop {
            case .own(let index):
                flush(&side)
                step = index
                made.append(.own((start + index) % n))
            case .at(let fraction, let of):
                waiting.append((fraction, of))
            }
        }
        flush(&side)
        return made
    }

    // MARK: Points both have

    /// The points with the same IDs, in the order of `a`'s, that go the same
    /// way round both: where some cross, as many as don't.
    static func sharedPoints(_ a: FreePath, _ b: FreePath) -> [(a: Int, b: Int)] {
        var byID: [UUID: Int] = [:]
        for (index, vertex) in b.vertices.enumerated() { if let id = vertex.id { byID[id] = index } }
        let pairs = a.vertices.enumerated().compactMap { index, vertex in vertex.id.flatMap { byID[$0] }.map { (a: index, b: $0) } }
        guard pairs.count > 1 else { return pairs }
        let turns = zip(pairs, pairs.dropFirst()).filter { $0.b > $1.b }.count + (a.closed && pairs[pairs.count - 1].b > pairs[0].b ? 1 : 0)
        if turns <= (a.closed ? 1 : 0) { return pairs }
        guard a.closed else { return longestRise(pairs) }
        var best: [(a: Int, b: Int)] = []
        let n = b.vertices.count
        for start in pairs.indices {
            // Counted round from this one, which is kept.
            let from = pairs[start].b
            let turned = (pairs[start...] + pairs[..<start]).map { (a: $0.a, b: ($0.b - from + n) % n) }
            let rise = longestRise(turned)
            if rise.first?.b == 0, rise.count > best.count { best = rise.map { (a: $0.a, b: ($0.b + from) % n) } }
        }
        return best.sorted { $0.a < $1.a }
    }

    private static func longestRise(_ pairs: [(a: Int, b: Int)]) -> [(a: Int, b: Int)] {
        var length = [Int](repeating: 1, count: pairs.count), before = [Int?](repeating: nil, count: pairs.count)
        for i in pairs.indices {
            for j in 0..<i where pairs[j].b < pairs[i].b && length[j] + 1 > length[i] {
                length[i] = length[j] + 1
                before[i] = j
            }
        }
        guard var at = length.indices.max(by: { length[$0] < length[$1] }) else { return [] }
        var rise = [pairs[at]]
        while let next = before[at] {
            rise.append(pairs[next])
            at = next
        }
        return rise.reversed()
    }

    private static func nearestPoints(_ a: FreePath, _ b: FreePath) -> (a: Int, b: Int) {
        var best = (a: 0, b: 0), least = Double.infinity
        for i in a.vertices.indices {
            for j in b.vertices.indices {
                let apart = (a.vertices[i].point - b.vertices[j].point).length
                if apart < least { (best, least) = ((i, j), apart) }
            }
        }
        return best
    }
}

/// A place on a path: a stretch, and how far along its curve (0...1).
struct PathPlace: Equatable, Sendable {
    var segment: Int
    var t: Double
}

/// How long the stretches of part of a path are, to find a place a part of
/// the way along it.
private struct PathLengths {
    private static let chords = 16
    /// For each stretch, how far along it each of its chords ends; one
    /// number, its length, for a straight one.
    private var tables: [[Double]] = []
    /// How far along each stretch begins, and the last ends.
    private var starts: [Double] = [0]

    init(_ path: FreePath, from start: Int, segments: Int) {
        for step in 0..<segments {
            let index = (start + step) % path.vertices.count
            let (p0, c1, c2, p3) = path.segment(index)
            var table: [Double] = []
            if path.isStraight(index) {
                table = [(p3 - p0).length]
            } else {
                var last = p0, length = 0.0
                for chord in 1...Self.chords {
                    let point = FreePath.bezier(p0, c1, c2, p3, Double(chord) / Double(Self.chords))
                    length += (point - last).length
                    table.append(length)
                    last = point
                }
            }
            tables.append(table)
            starts.append(starts[step] + (table.last ?? 0))
        }
    }

    private var whole: Double { starts.last ?? 0 }

    /// How far along the point `step` stretches on is, 0...1.
    func fraction(_ step: Int) -> Double {
        whole > 0 ? starts[step] / whole : Double(step) / Double(max(1, tables.count))
    }

    /// Where on stretch `step` the place `fraction` of the way along is, as
    /// its curve counts; its nearer end when it isn't on that stretch.
    func t(at fraction: Double, onStep step: Int) -> Double {
        let table = tables[step], length = table.last ?? 0
        guard length > 0 else { return 0.5 }
        let along = (fraction * whole - starts[step]).clamped(between: 0, and: length)
        guard table.count > 1 else { return along / length }
        let chord = table.firstIndex { $0 >= along } ?? table.count - 1
        let before = chord > 0 ? table[chord - 1] : 0
        let within = table[chord] > before ? (along - before) / (table[chord] - before) : 0
        return (Double(chord) + within) / Double(table.count)
    }
}

/// The pairs of keyframes worked out last: a blend is asked for at every
/// frame, and the two either side of it stay the same for many.
private final class PathBlendCache: Sendable {
    static let shared = PathBlendCache()

    private struct Key: Hashable {
        var from: ComponentValue
        var to: ComponentValue
    }

    private let pairs = OSAllocatedUnfairLock(initialState: [Key: PathBlend?]())

    func pair(_ from: ComponentValue, _ to: ComponentValue) -> PathBlend? {
        let key = Key(from: from, to: to)
        if let known = pairs.withLock({ $0[key] }) { return known }
        let pair = PathBlend.pair(from, to)
        pairs.withLock {
            if $0.count >= 128 { $0.removeAll() }
            $0[key] = .some(pair)
        }
        return pair
    }
}

// MARK: - By shape

/// Matches a shape drawn afresh to another, point to point, by where they are
/// on it: the two laid over each other at one size and turned to fit, and the
/// pairs taken that go the same way round both and lie nearest. A point with
/// none near enough is left without, and gets a counterpart where they blend.
///
/// A project may be saved with nothing but a mark that its points are matched
/// so, so another way of matching would change how it looks.
enum PathMatcher {
    /// `path` with the IDs of the points of `other` its own were matched to,
    /// and new ones for the rest. `pins`, points of `path` by those of
    /// `other`, are kept, and the rest matched between them.
    static func matched(_ path: FreePath, to other: FreePath, keeping pins: [Int: Int] = [:]) -> FreePath {
        var path = path
        let pairs = pairs(other, path, keeping: pins)
        for index in path.vertices.indices { path.vertices[index].id = nil }
        for pair in pairs { path.vertices[pair.b].id = other.vertices[pair.a].id }
        path.nameAll()
        return path
    }

    /// `path` the way round `other` goes: a closed one with its inside on
    /// the same side, an open one from the end nearer the other's start.
    static func oriented(_ path: FreePath, like other: FreePath) -> FreePath {
        guard path.vertices.count >= 2, other.vertices.count >= 2 else { return path }
        if path.closed {
            let own = path.signedArea, others = other.signedArea
            return own * others < 0 ? PenTool.reversed(path) : path
        }
        let a = Laid(other), b = Laid(path), last = a.places.count - 1, end = b.places.count - 1
        let along = (a.places[0] - b.places[0]).length + (a.places[last] - b.places[end]).length
        let against = (a.places[0] - b.places[end]).length + (a.places[last] - b.places[0]).length
        return against < along ? PenTool.reversed(path) : path
    }

    /// What leaving a point without a pair costs: two are a pair where that
    /// costs less than leaving both, so up to about a quarter of the shape's
    /// own size apart.
    private static let alone = 0.04
    /// What a corner paired with a point as flat as can be adds.
    private static let corner = 0.1
    /// How many places the two may begin at are tried, the likeliest first.
    private static let starts = 24
    /// How often the two are turned to fit and matched again.
    private static let turns = 4

    private static func pairs(_ a: FreePath, _ b: FreePath, keeping pins: [Int: Int]) -> [(a: Int, b: Int)] {
        let n = a.vertices.count, m = b.vertices.count
        guard n > 0, m > 0 else { return [] }
        let one = Laid(a)
        var two = Laid(b)
        func cost(_ i: Int, _ j: Int) -> Double {
            let apart = one.places[i] - two.places[j], turn = (one.turns[i] - two.turns[j]) / .pi
            return Double(apart.dx * apart.dx + apart.dy * apart.dy) + corner * turn * turn
        }
        let held = pins.map { (a: $0.value, b: $0.key) }.filter { $0.a < n && $0.b < m }.sorted { $0.a < $1.a }
        guard held.isEmpty else {
            var found = held
            for (number, pin) in held.enumerated() {
                let isLast = number + 1 == held.count
                guard a.closed || !isLast else { break }
                let next = held[(number + 1) % held.count]
                let rows = held.count == 1 ? n - 1 : (next.a - pin.a + n) % n - 1, columns = held.count == 1 ? m - 1 : (next.b - pin.b + m) % m - 1
                found += aligned(rows.indicesAfter(pin.a, of: n), columns.indicesAfter(pin.b, of: m), cost).pairs
            }
            if !a.closed, let first = held.first, let last = held.last {
                found += aligned(Array(0..<first.a), Array(0..<first.b), cost).pairs
                found += aligned(Array((last.a + 1)..<max(last.a + 1, n)), Array((last.b + 1)..<max(last.b + 1, m)), cost).pairs
            }
            return found.sorted { $0.a < $1.a }
        }
        func matching() -> (cost: Double, pairs: [(a: Int, b: Int)]) {
            var best = aligned(Array(0..<n), Array(0..<m), cost)
            guard a.closed else { return best }
            for start in (0..<m).sorted(by: { (cost(0, $0), $0) < (cost(0, $1), $1) }).prefix(starts) where start > 0 {
                let found = aligned(Array(0..<n), Array(start..<m) + Array(0..<start), cost)
                if found.cost < best.cost - 1e-12 { best = found }
            }
            return best
        }
        var best = matching()
        // Turned to lie over the other as those pairs have it, which brings
        // more within reach: a head that tilts.
        for _ in 0..<turns where best.pairs.count > 1 {
            var along = 0.0, across = 0.0
            for pair in best.pairs {
                let p = two.places[pair.b], q = one.places[pair.a]
                along += Double(p.x * q.x + p.y * q.y)
                across += Double(p.x * q.y - p.y * q.x)
            }
            let turn = CGAffineTransform(rotationAngle: atan2(across, along))
            let before = two.places
            two.places = before.map { $0.applying(turn) }
            let found = matching()
            guard found.cost < best.cost - 1e-9 else {
                two.places = before
                break
            }
            best = found
        }
        if best.pairs.isEmpty {
            // Nothing alike: something has to go to something.
            let all = (0..<n).flatMap { i in (0..<m).map { (a: i, b: $0) } }
            return all.min { cost($0.a, $0.b) < cost($1.a, $1.b) }.map { [$0] } ?? []
        }
        return best.pairs
    }

    /// The pairs between two rows of points, in order, that cost least.
    private static func aligned(_ a: [Int], _ b: [Int], _ cost: (Int, Int) -> Double) -> (cost: Double, pairs: [(a: Int, b: Int)]) {
        let width = b.count + 1
        guard !a.isEmpty, !b.isEmpty else { return (alone * Double(a.count + b.count), []) }
        var costs = [Double](repeating: 0, count: (a.count + 1) * width)
        /// 0: a pair; 1: `a`'s alone; 2: `b`'s alone.
        var ways = [UInt8](repeating: 2, count: costs.count)
        for j in 1...b.count { costs[j] = alone * Double(j) }
        for i in 1...a.count {
            costs[i * width] = alone * Double(i)
            ways[i * width] = 1
            for j in 1...b.count {
                let at = i * width + j
                let both = costs[at - width - 1] + cost(a[i - 1], b[j - 1])
                let first = costs[at - width] + alone, second = costs[at - 1] + alone
                if both <= first, both <= second {
                    (costs[at], ways[at]) = (both, 0)
                } else if first <= second {
                    (costs[at], ways[at]) = (first, 1)
                } else {
                    (costs[at], ways[at]) = (second, 2)
                }
            }
        }
        var i = a.count, j = b.count, pairs: [(a: Int, b: Int)] = []
        while i > 0 || j > 0 {
            switch ways[i * width + j] {
            case 0:
                pairs.append((a[i - 1], b[j - 1]))
                i -= 1
                j -= 1
            case 1: i -= 1
            default: j -= 1
            }
        }
        return (costs[costs.count - 1], pairs.reversed())
    }

    /// A path's points as laid over another's: from the middle of its
    /// outline, in its own size, with how sharply each turns (0 straight on,
    /// pi back the way it came).
    private struct Laid {
        var places: [CGPoint]
        var turns: [Double]

        init(_ path: FreePath) {
            // By the outline, not by its points, which may be closer together
            // on one side.
            var middle = CGVector.zero, whole = 0.0, chords: [(place: CGPoint, length: Double)] = []
            for segment in 0..<path.segmentCount {
                var last = path.vertices[segment].point
                let steps = path.isStraight(segment) ? 4 : 8
                for step in 1...steps {
                    let point = path.point(onSegment: segment, at: Double(step) / Double(steps)), length = (point - last).length
                    let place = FreePath.lerp(last, point, 0.5)
                    chords.append((place, length))
                    middle = CGVector(dx: middle.dx + place.x * length, dy: middle.dy + place.y * length)
                    whole += length
                    last = point
                }
            }
            let center = whole > 0 ? CGPoint(x: middle.dx / whole, y: middle.dy / whole) : path.vertices.first?.point ?? .zero
            let spread = whole > 0 ? (chords.reduce(0) { $0 + pow(($1.place - center).length, 2) * $1.length } / whole).squareRoot() : 0
            let size = spread > 1e-9 ? spread : 1
            places = path.vertices.map { CGPoint(x: ($0.point.x - center.x) / size, y: ($0.point.y - center.y) / size) }
            let n = path.vertices.count
            turns = path.vertices.indices.map { index in
                guard n > 2, path.closed || index > 0 && index < n - 1 else { return 0 }
                let here = path.vertices[index]
                let before = path.vertices[(index + n - 1) % n], after = path.vertices[(index + 1) % n]
                func direction(_ tangent: CGVector, _ far: CGPoint, _ end: CGPoint) -> CGVector {
                    if tangent.length > 1e-9 { return tangent }
                    return (far - here.point).length > 1e-9 ? far - here.point : end - here.point
                }
                let back = direction(here.inTangent, before.outHandle, before.point), on = direction(here.outTangent, after.inHandle, after.point)
                guard back.length > 1e-9, on.length > 1e-9 else { return 0 }
                return .pi - acos((Double(back.dx * on.dx + back.dy * on.dy) / (back.length * on.length)).clamped(between: -1, and: 1))
            }
        }
    }
}

private extension Int {
    /// This many indices after `start`, going round `count`.
    func indicesAfter(_ start: Int, of count: Int) -> [Int] {
        self > 0 ? (1...self).map { (start + $0) % count } : []
    }
}

// MARK: - Paths

extension FreePath {
    /// The path a control's value holds, its points named as the value says.
    init(_ value: ComponentValue, closed: Bool) {
        self.init(values: value.values, closed: closed)
        guard let ids = value.points?.ids, ids.count == vertices.count else { return }
        for index in vertices.indices { vertices[index].id = ids[index] }
    }

    /// Whether it has points, all of them with an ID.
    var isNamed: Bool { !vertices.isEmpty && vertices.allSatisfy { $0.id != nil } }

    /// Gives an ID to each point that has none.
    mutating func nameAll() {
        for index in vertices.indices where vertices[index].id == nil { vertices[index].id = UUID() }
    }

    /// The area it encloses, below nothing when it goes round the other way.
    var signedArea: Double {
        // Exact for a cubic, whose area is a polynomial of degree five.
        let offset = 0.6.squareRoot() / 2
        let samples = [(0.5 - offset, 5.0 / 18), (0.5, 8.0 / 18), (0.5 + offset, 5.0 / 18)]
        return (0..<segmentCount).reduce(0) { area, index in
            let (p0, c1, c2, p3) = segment(index)
            if isStraight(index) { return area + Double(p0.x * p3.y - p3.x * p0.y) / 2 }
            return samples.reduce(area) { area, sample in
                let (t, weight) = sample, u = 1 - t
                let at = Self.bezier(p0, c1, c2, p3, t)
                let a = c1 - p0, b = c2 - c1, c = p3 - c2
                let dx = 3 * (u * u * a.dx + 2 * u * t * b.dx + t * t * c.dx), dy = 3 * (u * u * a.dy + 2 * u * t * b.dy + t * t * c.dy)
                return area + weight * Double(at.x * dy - at.y * dx) / 2
            }
        }
    }

    /// Splits stretch `index` at each of `ts` (0...1, in order), shortening
    /// the tangents of its ends, and returns the points made without putting
    /// them in; the outline with them there is the same.
    fileprivate mutating func splitting(segment index: Int, at ts: [Double]) -> [Vertex] {
        let next = segmentEnd(index)
        let straight = isStraight(index)
        let (start, first, second, end) = segment(index)
        if straight { return ts.map { Vertex(Self.lerp(start, end, $0)) } }
        var made: [Vertex] = [], p0 = start, c1 = first, c2 = second, done = 0.0
        for t in ts {
            let u = 1 - done > 1e-12 ? ((t - done) / (1 - done)).clamped(between: 0, and: 1) : 1
            let p01 = Self.lerp(p0, c1, u), p12 = Self.lerp(c1, c2, u), p23 = Self.lerp(c2, end, u)
            let p012 = Self.lerp(p01, p12, u), p123 = Self.lerp(p12, p23, u), middle = Self.lerp(p012, p123, u)
            if made.isEmpty { vertices[index].outTangent = p01 - p0 } else { made[made.count - 1].outTangent = p01 - p0 }
            made.append(Vertex(middle, in: p012 - middle, out: p123 - middle))
            (p0, c1, c2, done) = (middle, p123, p23, t)
        }
        vertices[next].inTangent = c2 - end
        return made
    }
}

extension ComponentValue {
    /// A path's numbers, with its points' IDs where all have one.
    init(path: FreePath) {
        self.init(values: path.values, points: path.isNamed ? PathPoints(ids: path.vertices.compactMap(\.id), closed: path.closed) : nil)
    }
}
