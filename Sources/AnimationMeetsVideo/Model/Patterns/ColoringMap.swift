import CoreGraphics
import os

/// Which coloring each instance takes: what each move of the layout does to
/// the colorings, as the coloring each becomes. With one coloring there is
/// nothing to do, and the drawing asks this all the same
/// (docs/pattern-designer.md, "Alternating colors").
struct ColoringMap: Equatable, Sendable {
    var count = 1
    /// For each of `PatternGeometry.moves`.
    var moves: [[Int]] = []
    /// For the two strides.
    var across: [Int] = [0]
    var down: [Int] = [0]
    /// How many colorings on the home instance is: 0 has the art's own.
    var start = 0

    static let one = ColoringMap()

    /// The home instance has the first, unless `start` says another.
    func coloring(of instance: PatternInstance) -> Int {
        guard count > 1 else { return 0 }
        let coloring = moves.indices.contains(instance.move) ? moves[instance.move][0] : 0
        return (slid(coloring, across: instance.across, down: instance.down) + start) % count
    }

    /// What so many strides make of a coloring.
    private func slid(_ start: Int, across a: Int, down d: Int) -> Int {
        var coloring = start
        func apply(_ swap: [Int], _ times: Int) {
            guard swap.count == count else { return }
            // Swapped over and over, it comes round.
            var round = [coloring], next = swap[coloring]
            while next != coloring, round.count <= count {
                round.append(next)
                next = swap[next]
            }
            coloring = round[((times % round.count) + round.count) % round.count]
        }
        apply(across, a)
        apply(down, d)
        return coloring
    }

    /// How many of each stride, going straight along it, bring the colorings
    /// round: what Contents in strides counts in, two cells on a two-color
    /// checkerboard.
    var rounds: [Int] {
        func times(_ step: (Int) -> (Int, Int)) -> Int { (1...max(count, 1)).first { isKept(across: step($0).0, down: step($0).1) } ?? 1 }
        return [times { ($0, 0) }, times { (0, $0) }]
    }

    /// Whether so many strides leave every instance its coloring, and so the
    /// whole pattern as it was.
    func isKept(across: Int, down: Int) -> Bool {
        count < 2 || (0..<count).allSatisfy { slid($0, across: across, down: down) == $0 }
    }
}

// MARK: - Finding the rule

extension ColoringMap {
    /// Turns `count` colorings about among the instances of `geometry`'s
    /// layout, so that as few as can be share an edge with one of their own.
    /// Each stride and each move goes on by so many colorings, the same
    /// wherever it is made, so the pattern repeats; of the rules that do as
    /// well, one that has every coloring somewhere, that its turns and flips
    /// keep too, and that gives the colorings as many instances each. Three
    /// can't be kept by a flip between neighbors, which takes two at most,
    /// so there only the slides keep them.
    init(_ count: Int, on geometry: PatternGeometry) {
        guard count > 1 else { return }
        self = Self.found.withLock { [cell = geometry.cell, layout = geometry.layout] found in
            // Two go by the rule without a Stagger with any, so they don't
            // change places as one begins.
            let leans = count > 2 && cell.stagger < 0
            let key = Key(layout: layout, count: count, axis: cell.staggerAxis, isBack: leans)
            if let known = found[key] { return known }
            var plain = PatternCell(width: 100, height: 60, size: 80)
            plain.staggerAxis = cell.staggerAxis
            plain.point = 0.25
            plain.stagger = count > 2 ? (leans ? -0.5 : 0.5) : 0
            let map = Self.search(count, PatternGeometry(layout, plain))
            found[key] = map
            return map
        }
    }

    private struct Key: Hashable {
        var layout: PatternLayout
        var count: Int
        var axis: PatternCell.StaggerAxis
        var isBack: Bool
    }

    private static let found = OSAllocatedUnfairLock(initialState: [Key: ColoringMap]())

    private static func search(_ count: Int, _ geometry: PatternGeometry) -> ColoringMap {
        let moves = geometry.moves.indices
        // Every pair of cells along an edge, from each move's instance.
        let beside = geometry.sideNeighbors
        let pairs = moves.map { m in beside.compactMap { geometry.instance(made: geometry.move($0).concatenating(geometry.moves[m])) } }
        let after = moves.map { m in moves.compactMap { geometry.instance(made: geometry.moves[$0].concatenating(geometry.moves[m])) } }
        var best: (cost: [Int], shifts: [Int], a: Int, d: Int)?

        for a in 0..<count {
            for d in 0..<count {
                var shifts = [0]
                func color(_ one: PatternInstance) -> Int { (((shifts[one.move] + a * one.across + d * one.down) % count) + count) % count }
                /// The alike neighbors of the moves given a shift so far.
                func alike(upTo last: Int) -> Int {
                    (0...last).reduce(0) { sum, m in
                        sum + pairs[m].count { $0.move <= last && max($0.move, m) == last && color($0) == shifts[m] }
                    }
                }
                func finish(_ conflicts: Int) {
                    // How many moves don't take each coloring to one other.
                    let uneven = after.count { made in
                        var goes: [Int: Int] = [:]
                        return zip(moves, made).contains { m, there in
                            defer { goes[shifts[m]] = color(there) }
                            return goes[shifts[m]].map { $0 != color(there) } ?? false
                        }
                    }
                    var uses = [Int](repeating: 0, count: count)
                    for shift in shifts { uses[shift] += 1 }
                    // Slides that change it even it out among the periods.
                    let spread = a != 0 || d != 0 ? 0 : (uses.max() ?? 0) - (uses.min() ?? 0)
                    let unused = a != 0 || d != 0 ? 0 : uses.count { $0 == 0 }
                    let cost = [conflicts, unused, uneven, spread, a == 0 ? 1 : 0, d == 0 ? 1 : 0, a + d]
                    if best.map({ cost.lexicographicallyPrecedes($0.cost) }) ?? true { best = (cost, shifts, a, d) }
                }
                func next(_ conflicts: Int) {
                    guard best.map({ conflicts <= $0.cost[0] }) ?? true else { return }
                    guard shifts.count < moves.count else { return finish(conflicts) }
                    for shift in 0..<count {
                        shifts.append(shift)
                        next(conflicts + alike(upTo: shifts.count - 1))
                        shifts.removeLast()
                    }
                }
                next(alike(upTo: 0))
            }
        }
        guard let best else { return .one }
        func on(by shift: Int) -> [Int] { (0..<count).map { ($0 + shift) % count } }
        return ColoringMap(count: count, moves: best.shifts.map(on), across: on(by: best.a), down: on(by: best.d))
    }
}

extension PatternGeometry {
    /// The neighbors that share more than a corner with the home cell.
    var sideNeighbors: [PatternInstance] {
        let near = 1e-6 * max(cellRadius, 1)
        return neighbors.filter { neighbor in
            let theirs = corners.map { $0.applying(move(neighbor)) }
            return corners.indices.contains { i in
                let a = corners[i], edge = corners[(i + 1) % corners.count] - a, length = Double(edge.length)
                guard length > near else { return false }
                return theirs.indices.contains { j in
                    let ends = [theirs[j] - a, theirs[(j + 1) % theirs.count] - a]
                    guard ends.allSatisfy({ abs(Double($0.dx * edge.dy - $0.dy * edge.dx)) / length < near }) else { return false }
                    let along = ends.map { Double($0.dx * edge.dx + $0.dy * edge.dy) / length }.sorted()
                    return min(along[1], length) - max(along[0], 0) > near
                }
            }
        }
    }

    /// The instance `transform` makes of the home one; nil for a move that
    /// isn't the layout's.
    func instance(made transform: CGAffineTransform) -> PatternInstance? {
        let near = 1e-6
        for (index, move) in moves.enumerated()
        where abs(move.a - transform.a) < near && abs(move.b - transform.b) < near && abs(move.c - transform.c) < near && abs(move.d - transform.d) < near {
            let strides = inStrides(CGVector(dx: transform.tx - move.tx, dy: transform.ty - move.ty))
            let across = strides.across.rounded(), down = strides.down.rounded()
            if abs(strides.across - across) < 1e-4, abs(strides.down - down) < 1e-4 { return PatternInstance(move: index, across: Int(across), down: Int(down)) }
        }
        return nil
    }

    /// Whether `coloring` leaves two cells along an edge alike.
    func hasAlikeNeighbors(_ coloring: ColoringMap) -> Bool {
        moves.contains { move in
            guard let one = instance(made: move) else { return false }
            return sideNeighbors.contains { neighbor in
                instance(made: self.move(neighbor).concatenating(move)).map { coloring.coloring(of: $0) == coloring.coloring(of: one) } ?? false
            }
        }
    }

    /// The two shortest slides that leave the pattern as it was with
    /// `coloring`, which may be several strides.
    func strides(keeping coloring: ColoringMap) -> (CGVector, CGVector) {
        guard coloring.count > 1 else { return strides }
        let reach = -coloring.count...coloring.count
        let kept = reach.flatMap { across in reach.map { (across, $0) } }.filter { $0 != (0, 0) && coloring.isKept(across: $0.0, down: $0.1) }
            .map { slide(across: Double($0.0), down: Double($0.1)) }
        // The two that take the least room between them are a period.
        var best: (area: Double, length: Double, pair: (CGVector, CGVector))?
        for i in kept.indices {
            for j in kept.indices where j > i {
                let area = abs(Double(kept[i].dx * kept[j].dy - kept[i].dy * kept[j].dx)), length = Double(kept[i].length + kept[j].length)
                guard area > 1e-6 * length * length else { continue }
                if let best, area > best.area * 1.0001 || area > best.area * 0.9999 && length >= best.length { continue }
                best = (area, length, (kept[i], kept[j]))
            }
        }
        return best?.pair ?? strides
    }
}
