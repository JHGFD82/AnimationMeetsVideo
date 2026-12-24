import CoreGraphics
import Foundation

/// Which instance: a move within the period, then whole strides.
struct PatternInstance: Hashable, Comparable, Sendable {
    /// The move within the period, by its place in `PatternGeometry.moves`.
    var move: Int
    /// How many of the first stride and of the second.
    var across: Int
    var down: Int

    static let home = PatternInstance(move: 0, across: 0, down: 0)

    /// The order they are drawn in, later over earlier: the table's within
    /// a period, and the periods one after another. Of two instances the
    /// same one is later wherever in the pattern the pair is.
    static func < (a: PatternInstance, b: PatternInstance) -> Bool {
        (a.down, a.across, a.move) < (b.down, b.across, b.move)
    }
}

/// Where a pattern's instances are (docs/pattern-designer.md, "Layouts"),
/// for one layout and the numbers of its cell. In pixels of the pattern's
/// frame, y down, measured from the cell's Center, which for a triangle is
/// its center of mass. No drawing and no interface: the drawing and the
/// designer ask it.
struct PatternGeometry: Equatable, Sendable {
    let layout: PatternLayout
    let cell: PatternCell
    /// The home instance's cell, its corners going round clockwise as seen.
    let corners: [CGPoint]
    /// The two slides that leave the whole pattern as it was.
    let strides: (CGVector, CGVector)
    /// The moves that make a period from the home instance, itself first.
    let moves: [CGAffineTransform]

    static func == (a: PatternGeometry, b: PatternGeometry) -> Bool {
        a.layout == b.layout && a.cell == b.cell
    }

    init(_ layout: PatternLayout, _ cell: PatternCell) {
        let cell = cell.limited
        self.layout = layout
        self.cell = cell
        let table = PatternTable(layout, cell)
        let center = Self.centroid(table.corners)
        let to = CGAffineTransform(translationX: -center.x, y: -center.y), from = CGAffineTransform(translationX: center.x, y: center.y)
        corners = table.corners.map { $0.applying(to) }
        strides = table.strides
        moves = table.moves.enumerated().map { $0 == 0 ? .identity : from.concatenating($1).concatenating(to) }
    }

    // MARK: Moves

    /// The move that makes `instance` from the home instance.
    func move(_ instance: PatternInstance) -> CGAffineTransform {
        let slide = slide(across: Double(instance.across), down: Double(instance.down))
        var move = moves[instance.move]
        move.tx += slide.dx
        move.ty += slide.dy
        return move
    }

    /// So many of each stride, in pixels.
    func slide(across: Double, down: Double) -> CGVector {
        CGVector(dx: strides.0.dx * across + strides.1.dx * down, dy: strides.0.dy * across + strides.1.dy * down)
    }

    /// `vector` in strides.
    func inStrides(_ vector: CGVector) -> (across: Double, down: Double) {
        let determinant = strides.0.dx * strides.1.dy - strides.0.dy * strides.1.dx
        return (
            Double((vector.dx * strides.1.dy - vector.dy * strides.1.dx) / determinant),
            Double((strides.0.dx * vector.dy - strides.0.dy * vector.dx) / determinant)
        )
    }

    /// Whether a move flips the art, so its paths run the other way round.
    static func flips(_ move: CGAffineTransform) -> Bool { move.a * move.d - move.b * move.c < 0 }

    var hasFlips: Bool { moves.contains(where: Self.flips) }

    // MARK: The cell

    var cellArea: Double { abs(Self.signedArea(corners)) }

    /// The farthest corner from the Center.
    var cellRadius: Double { corners.map { Double(hypot($0.x, $0.y)) }.max() ?? 0 }

    var cellBox: CGRect { Self.box(corners) }

    /// Its middle, which a ripple changes an instance about.
    var cellMiddle: CGPoint { Self.centroid(corners) }

    /// The narrowest the cell is across, which says when it is too small to
    /// see.
    var narrowestWidth: Double { Self.narrowest(corners) }

    /// The narrowest the shape with these `corners` is across.
    static func narrowest(_ corners: [CGPoint]) -> Double {
        corners.indices.map { index in
            let a = corners[index], edge = corners[(index + 1) % corners.count] - a
            return corners.map { abs(Double(edge.dx * ($0.y - a.y) - edge.dy * ($0.x - a.x))) / edge.length }.max() ?? 0
        }.min() ?? 0
    }

    /// How far inside the home cell `point` is, from its nearest side;
    /// below zero outside.
    func depth(of point: CGPoint) -> Double {
        corners.indices.map { index in
            let a = corners[index], edge = corners[(index + 1) % corners.count] - a
            return Double(edge.dx * (point.y - a.y) - edge.dy * (point.x - a.x)) / edge.length
        }.min() ?? 0
    }

    /// The home cell with a point wherever a neighbor's corner lies partway
    /// along a side, as on Brick: the two sides of a shared edge then have
    /// the same points, and are rounded the same when they are filled.
    var outline: [CGPoint] {
        Self.split(corners, at: neighbors.flatMap { neighbor in corners.map { $0.applying(move(neighbor)) } })
    }

    var cellPath: CGPath {
        let path = CGMutablePath()
        path.addLines(between: outline)
        path.closeSubpath()
        return path
    }

    /// `ring` with each of `points` that lies along one of its sides put in.
    static func split(_ ring: [CGPoint], at points: [CGPoint]) -> [CGPoint] {
        ring.indices.flatMap { index -> [CGPoint] in
            let a = ring[index], edge = ring[(index + 1) % ring.count] - a, length = edge.length
            guard length > 1e-9 else { return [a] }
            var along: [(at: Double, point: CGPoint)] = []
            for point in points {
                let from = point - a
                let at = Double(from.dx * edge.dx + from.dy * edge.dy) / length
                let off = abs(Double(edge.dx * from.dy - edge.dy * from.dx)) / length
                guard off < 1e-6, at > 1e-6, at < length - 1e-6, !along.contains(where: { abs($0.at - at) < 1e-6 }) else { continue }
                along.append((at, point))
            }
            return [a] + along.sorted { $0.at < $1.at }.map(\.point)
        }
    }

    // MARK: Which instances

    /// How near an edge a point is on it, in pixels.
    private static let edge = 1e-7

    /// The instance whose cell has `point`: one and no more, on an edge or
    /// a corner too, where the first in order has it.
    func instance(at point: CGPoint) -> PatternInstance {
        let radius = cellRadius + 1e-6
        let box = CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
        let depths = moves.indices.flatMap { instances(of: $0, centeredIn: box) }
            .map { (instance: $0, depth: depth(of: point.applying(move($0).inverted()))) }
        guard let deepest = depths.map(\.depth).max() else { return .home }
        return depths.filter { $0.depth > deepest - Self.edge }.map(\.instance).min() ?? .home
    }

    /// The instances of one move whose centers are in `box`.
    private func instances(of index: Int, centeredIn box: CGRect) -> [PatternInstance] {
        let start = CGPoint(x: moves[index].tx, y: moves[index].ty)
        let ends = Self.corners(of: box).map { inStrides($0 - start) }
        guard let a0 = ends.map(\.across).min(), let a1 = ends.map(\.across).max(), let d0 = ends.map(\.down).min(), let d1 = ends.map(\.down).max(),
              [a0, a1, d0, d1].allSatisfy({ $0.isFinite && abs($0) < 1e9 })
        else { return [] }
        var found: [PatternInstance] = []
        for down in stride(from: Int(d0.rounded(.up)), through: Int(d1.rounded(.down)), by: 1) {
            for across in stride(from: Int(a0.rounded(.up)), through: Int(a1.rounded(.down)), by: 1) {
                let slide = slide(across: Double(across), down: Double(down))
                if box.contains(start + slide) { found.append(PatternInstance(move: index, across: across, down: down)) }
            }
        }
        return found
    }

    /// About how many instances `instances(touching:art:placedBy:)` would
    /// give, without listing them.
    func instanceCount(touching rect: CGRect, art: CGRect, placedBy placement: CGAffineTransform) -> Double {
        let area = abs(Double(placement.a * placement.d - placement.b * placement.c)) * cellArea
        guard area > 0 else { return .infinity }
        let box = art.applying(placement)
        return Double((rect.width + box.width) * (rect.height + box.height)) / area
    }

    /// The instances whose art, `art` in the home instance, may touch
    /// `rect`, in the order they are drawn. `placement` takes the pattern
    /// to where `rect` is measured: its Offset, fit and Contents.
    func instances(touching rect: CGRect, art: CGRect, placedBy placement: CGAffineTransform = .identity) -> [PatternInstance] {
        guard !art.isNull, !rect.isNull, abs(placement.a * placement.d - placement.b * placement.c) > 1e-12 else { return [] }
        // The art's farthest corner from the Center, turned any way.
        let reach = (Self.corners(of: art).map { hypot($0.x, $0.y) }.max() ?? 0) + 1e-6
        let box = rect.applying(placement.inverted()).insetBy(dx: -reach, dy: -reach)
        return moves.indices
            .flatMap { instances(of: $0, centeredIn: box) }
            .filter { art.applying(move($0).concatenating(placement)).insetBy(dx: -1e-6, dy: -1e-6).intersects(rect) }
            .sorted()
    }

    /// The instances whose cells touch the home cell, at a corner alone
    /// too, without the home instance.
    var neighbors: [PatternInstance] {
        let near = 1e-6 * max(cellRadius, 1)
        return instances(touching: cellBox.insetBy(dx: -near, dy: -near), art: cellBox).filter { instance in
            guard instance != .home else { return false }
            let move = move(instance), back = move.inverted()
            return corners.contains { depth(of: $0.applying(move)) > -near || depth(of: $0.applying(back)) > -near }
        }
    }

    // MARK: Lines and points of the symmetry

    /// Each mirror line, turning point and glide axis that is along a
    /// side of the home cell or inside it, once, with the instance whose move it is: what limits the art,
    /// for the layout's picture and for snapping.
    func symmetries() -> [(instance: PatternInstance, symmetry: PlaneSymmetry)] {
        let near = 1e-6 * max(cellRadius, 1)
        var found: [(instance: PatternInstance, symmetry: PlaneSymmetry)] = []
        for instance in instances(touching: cellBox.insetBy(dx: -cellRadius, dy: -cellRadius), art: cellBox) {
            let symmetry = PlaneSymmetry(move(instance), tolerance: near)
            switch symmetry {
            case .none, .slide:
                continue
            case .turn(let center, let angle):
                guard depth(of: center) > -near else { continue }
                // Where a third of a turn works so do two; the smallest
                // says how many instances meet there.
                let same = found.firstIndex {
                    if case .turn(let other, _) = $0.symmetry { (other - center).length < near } else { false }
                }
                guard let same else {
                    found.append((instance, symmetry))
                    continue
                }
                if case .turn(_, let was) = found[same].symmetry, abs(angle) < abs(was) - 1e-9 { found[same] = (instance, symmetry) }
            case .mirror(let point, let direction), .glide(let point, let direction, _):
                let sides = corners.map { Double(($0.x - point.x) * direction.dy - ($0.y - point.y) * direction.dx) }
                // Along a side or through the inside: one that only touches
                // a corner limits nothing.
                guard let least = sides.min(), let most = sides.max(),
                      least < -near && most > near || sides.filter({ abs($0) <= near }).count > 1,
                      !found.contains(where: { $0.symmetry.isSameLine(as: symmetry, within: near) })
                else { continue }
                found.append((instance, symmetry))
            }
        }
        return found
    }

    // MARK: Tiles

    /// The shape one instance fills: its cell, pushed out where `art`
    /// overhangs it and in where the art of the others does,
    /// `(C − every gA) ∪ A`.
    func tile(art: CGPath) -> CGPath {
        let whole = art.normalized(using: .winding)
        guard !whole.isEmpty else { return cellPath }
        var tile = cellPath
        for instance in instances(touching: cellBox, art: whole.boundingBoxOfPath) where instance != .home {
            var move = move(instance)
            guard let image = whole.copy(using: &move) else { continue }
            tile = tile.subtracting(image.normalized(using: .winding), using: .winding)
        }
        return tile.union(whole, using: .winding)
    }

    /// The instances whose art the home instance's lies over, where the
    /// two aren't the same picture. A tile only fits its neighbors without
    /// any.
    func overlaps(art: CGPath) -> [PatternInstance] {
        let whole = art.normalized(using: .winding), box = whole.boundingBoxOfPath
        let area = Self.area(whole)
        guard area > 0 else { return [] }
        // A sliver along a shared edge is rounding.
        let sliver = max(area * 1e-5, 1e-6)
        return instances(touching: box, art: box).filter { instance in
            guard instance != .home else { return false }
            var move = move(instance)
            guard let image = whole.copy(using: &move)?.normalized(using: .winding) else { return false }
            let shared = Self.area(whole.intersection(image, using: .winding))
            return shared > sliver && area - shared > sliver
        }
    }

    // MARK: Shapes

    /// The area inside `path`, by the nonzero rule, its curves cut into
    /// lines.
    static func area(_ path: CGPath) -> Double {
        guard !path.isEmpty else { return 0 }
        let box = path.boundingBoxOfPath
        let fine = max(max(box.width, box.height) * 1e-5, 1e-6)
        var total = 0.0
        var ring: [CGPoint] = []
        func close() {
            if ring.count > 2 { total += signedArea(ring) }
            ring = []
        }
        // Normalized: no overlaps, and a hole runs against what it is in.
        path.normalized(using: .winding).flattened(threshold: fine).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint:
                close()
                ring = [element.pointee.points[0]]
            case .addLineToPoint:
                ring.append(element.pointee.points[0])
            case .closeSubpath:
                close()
            default:
                break
            }
        }
        close()
        return abs(total)
    }

    static func signedArea(_ ring: [CGPoint]) -> Double {
        ring.indices.reduce(0.0) { sum, index in
            let a = ring[index], b = ring[(index + 1) % ring.count]
            return sum + Double(a.x * b.y - b.x * a.y) / 2
        }
    }

    private static func centroid(_ ring: [CGPoint]) -> CGPoint {
        let area = signedArea(ring)
        var x = 0.0, y = 0.0
        for index in ring.indices {
            let a = ring[index], b = ring[(index + 1) % ring.count]
            let cross = Double(a.x * b.y - b.x * a.y)
            x += Double(a.x + b.x) * cross
            y += Double(a.y + b.y) * cross
        }
        return CGPoint(x: x / (6 * area), y: y / (6 * area))
    }

    private static func box(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .null }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private static func corners(of box: CGRect) -> [CGPoint] {
        [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
    }
}
