import CoreGraphics
import Foundation

/// A part of the art ready to be filled for every instance: its paths made
/// simple, cut to the cell where they are to be, and with the same points
/// on both sides of every edge two instances share, which is what keeps
/// the shared edge from showing (docs/pattern-designer.md, "Filling
/// paths").
struct PatternPaths {
    struct Shape {
        var area: CGPath
        /// The same area run round the other way, for flipped instances:
        /// a flip turns a path's direction, and two directions cancel where
        /// they overlap.
        var reversed: CGPath?
        var paint: PatternArt.Paint
    }

    /// What is covered, by all the paints together.
    var covered: CGPath
    var coveredReversed: CGPath?
    /// What each paint colors.
    var shapes: [Shape]
    var box: CGRect

    /// Nil when there is nothing of `part` to draw.
    init?(_ part: PatternArt.Part, in geometry: PatternGeometry, isCut: Bool) {
        var areas = part.paints.map(\.area)
        if isCut {
            let cell = geometry.cellPath
            areas = areas.map { $0.intersection(cell, using: .winding).normalized(using: .winding) }
        }
        let kept = zip(part.paints, areas).filter { !$1.isEmpty }
        guard !kept.isEmpty else { return nil }
        let boxes = kept.map(\.1.boundingBoxOfPath)
        box = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
        let moves: [CGAffineTransform] = isCut
            ? geometry.neighbors.map(geometry.move)
            : geometry.instances(touching: box, art: box).filter { $0 != .home }.map(geometry.move)
        areas = Self.sharing(kept.map(\.1), along: isCut ? geometry.corners : nil, with: moves)
        let flips = geometry.hasFlips

        let joined = CGMutablePath()
        for area in areas { joined.addPath(area) }
        covered = joined
        coveredReversed = flips ? joined.reversedDirection() : nil
        var colored = areas
        if isCut, areas.count > 1 {
            // Added up rather than laid over, so each point of an instance
            // must be in one of its paints: those above are cut out.
            var above = areas[areas.count - 1]
            for index in areas.indices.dropLast().reversed() {
                colored[index] = areas[index].subtracting(above, using: .winding)
                above = above.union(areas[index], using: .winding)
            }
        }
        shapes = zip(kept.map(\.0), colored).filter { !$1.isEmpty }.map { paint, area in
            Shape(area: area, reversed: flips ? area.reversedDirection() : nil, paint: paint)
        }
    }

    /// The cell of `geometry`, where all of it is covered; nil otherwise.
    func wholeCell(of geometry: PatternGeometry) -> CGPath? {
        let cell = geometry.cellPath
        let bare = PatternGeometry.area(cell.subtracting(covered, using: .winding))
        return bare < 1e-6 * geometry.cellArea ? cell : nil
    }

    /// The one color all of it is, if it is.
    var flatColor: [Double]? {
        guard let first = shapes.first?.paint, first.gradient == nil, shapes.allSatisfy({ $0.paint.gradient == nil && $0.paint.color == first.color })
        else { return nil }
        return first.color
    }

    /// `areas` with a point wherever one of their points, or its image under
    /// one of `moves`, lies partway along a straight side of theirs.
    /// With `cell`, only what is on its edge is looked at, and is put
    /// exactly there.
    static func sharing(_ areas: [CGPath], along cell: [CGPoint]?, with moves: [CGAffineTransform]) -> [CGPath] {
        var points: [CGPoint] = cell ?? []
        let corners = cell.map(CellEdge.init)
        let areas = corners.map { edge in areas.map { $0.mappingPoints(edge.settled) } } ?? areas
        for area in areas {
            area.applyWithBlock { element in
                let count: Int
                switch element.pointee.type {
                case .moveToPoint, .addLineToPoint: count = 1
                case .addQuadCurveToPoint: count = 2
                case .addCurveToPoint: count = 3
                default: return
                }
                let point = element.pointee.points[count - 1]
                if corners?.has(point) ?? true { points.append(point) }
            }
        }
        // Sorted across, so a side looks only at those above and below it.
        let images = (points + moves.flatMap { move in points.map { $0.applying(move) } }).sorted { $0.x < $1.x }
        guard !images.isEmpty else { return areas }
        return areas.map { $0.splittingSides(at: images) }
    }

    /// A cell's edge, for telling what lies on it.
    private struct CellEdge {
        let corners: [CGPoint]
        let near: Double

        init(_ corners: [CGPoint]) {
            self.corners = corners
            near = 1e-5 * max(corners.map { Double(hypot($0.x, $0.y)) }.max() ?? 1, 1)
        }

        func has(_ point: CGPoint) -> Bool { nearest(point).distance < near }

        private func nearest(_ point: CGPoint) -> (point: CGPoint, distance: Double) {
            var best = (point: point, distance: Double.infinity)
            for index in corners.indices {
                let a = corners[index], edge = corners[(index + 1) % corners.count] - a
                let from = point - a
                let along = (Double(from.dx * edge.dx + from.dy * edge.dy) / Double(edge.dx * edge.dx + edge.dy * edge.dy)).clamped(between: 0, and: 1)
                let on = along == 0 ? a : along == 1 ? corners[(index + 1) % corners.count] : a + edge * along
                let distance = (point - on).length
                if distance < best.distance { best = (on, distance) }
            }
            return best
        }

        /// `point`, brought onto a corner or side it is within rounding of.
        func settled(_ point: CGPoint) -> CGPoint {
            for corner in corners where (corner - point).length < near { return corner }
            let nearest = nearest(point)
            return nearest.distance < near ? nearest.point : point
        }
    }
}

extension CGPath {
    /// The path with its points, handles too, moved by `change`.
    func mappingPoints(_ change: (CGPoint) -> CGPoint) -> CGPath {
        let result = CGMutablePath()
        applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint: result.move(to: change(p[0]))
            case .addLineToPoint: result.addLine(to: change(p[0]))
            case .addQuadCurveToPoint: result.addQuadCurve(to: change(p[1]), control: p[0])
            case .addCurveToPoint: result.addCurve(to: change(p[2]), control1: p[0], control2: p[1])
            case .closeSubpath: result.closeSubpath()
            @unknown default: break
            }
        }
        return result
    }

    /// The path with each of `points` (sorted across) that lies partway
    /// along a straight side of it made a point of that side.
    func splittingSides(at points: [CGPoint]) -> CGPath {
        let result = CGMutablePath()
        var last = CGPoint.zero, start = CGPoint.zero
        func line(to end: CGPoint) {
            let edge = end - last, squared = Double(edge.dx * edge.dx + edge.dy * edge.dy)
            if squared > 0 {
                let length = squared.squareRoot(), near = 1e-6 * max(1, length * 0.01)
                let low = min(last.x, end.x) - near, high = max(last.x, end.x) + near
                var index = points.partition(before: low)
                var on: [(at: Double, point: CGPoint)] = []
                while index < points.count, points[index].x <= high {
                    let from = points[index] - last
                    let at = Double(from.dx * edge.dx + from.dy * edge.dy) / length
                    if at > near, at < length - near, abs(Double(from.dx * edge.dy - from.dy * edge.dx)) / length < near {
                        on.append((at, points[index]))
                    }
                    index += 1
                }
                var previous = 0.0
                for (at, point) in on.sorted(by: { $0.at < $1.at }) where at - previous > near {
                    result.addLine(to: point)
                    previous = at
                }
            }
            result.addLine(to: end)
            last = end
        }
        applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                last = p[0]
                start = last
                result.move(to: last)
            case .addLineToPoint:
                line(to: p[0])
            case .addQuadCurveToPoint:
                last = p[1]
                result.addQuadCurve(to: last, control: p[0])
            case .addCurveToPoint:
                last = p[2]
                result.addCurve(to: last, control1: p[0], control2: p[1])
            case .closeSubpath:
                if last != start { line(to: start) }
                result.closeSubpath()
                last = start
            @unknown default:
                break
            }
        }
        return result
    }

    /// The same area run round the other way, point for point. Each part is
    /// closed, as an area's are.
    func reversedDirection() -> CGPath {
        enum Side {
            case line
            case quad(CGPoint)
            case cubic(CGPoint, CGPoint)
        }
        let result = CGMutablePath()
        var points: [CGPoint] = [], sides: [Side] = []
        func finish() {
            guard points.count > 1 else {
                points = []
                sides = []
                return
            }
            result.move(to: points[points.count - 1])
            for index in sides.indices.reversed() {
                switch sides[index] {
                case .line: result.addLine(to: points[index])
                case .quad(let control): result.addQuadCurve(to: points[index], control: control)
                case .cubic(let first, let second): result.addCurve(to: points[index], control1: second, control2: first)
                }
            }
            result.closeSubpath()
            points = []
            sides = []
        }
        applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                finish()
                points = [p[0]]
            case .addLineToPoint:
                points.append(p[0])
                sides.append(.line)
            case .addQuadCurveToPoint:
                points.append(p[1])
                sides.append(.quad(p[0]))
            case .addCurveToPoint:
                points.append(p[2])
                sides.append(.cubic(p[0], p[1]))
            case .closeSubpath:
                let start = points.first
                finish()
                // A path may go on from where it closed.
                points = start.map { [$0] } ?? []
            @unknown default:
                break
            }
        }
        finish()
        return result
    }
}

private extension [CGPoint] {
    /// The first of them, sorted across, not left of `x`.
    func partition(before x: CGFloat) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if self[middle].x < x { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
