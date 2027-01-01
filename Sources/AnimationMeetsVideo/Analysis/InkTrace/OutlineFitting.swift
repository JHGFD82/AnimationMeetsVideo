import CoreGraphics
import Foundation

// From a traced loop to a path to adjust by hand (see
// docs/mask-designer.md, "Following a line"): the area it encloses, that
// area's edge, and as few points with tangents as keep to it.

extension InkTrace {
    /// What `loop` encloses, with the line, to its middle or without it:
    /// 255 inside.
    func area(of loop: Loop, edge: Edge) -> SubjectMatte {
        var values = Self.filled(loop.points, width: width, height: height)
        guard edge != .middle else { return SubjectMatte(width: width, height: height, values: values) }
        // The line the loop runs along: ink joined to it, about as dark as
        // it is where the loop passes, each pixel reached from one of the
        // loop's.
        var from = [Int32](repeating: -1, count: values.count)
        var front: [(at: Int, least: UInt8)] = []
        for (k, point) in loop.points.enumerated() {
            let i = Int(point.y) * width + Int(point.x)
            guard from[i] < 0 else { continue }
            from[i] = Int32(k)
            // A loop over a step of brightness has no line to take in.
            if ink[i] >= InkSnap.inked { front.append((i, max(InkSnap.inked, UInt8(Double(ink[i]) * 0.35)))) }
        }
        // The loop may run along either side of the line, so most of
        // its width is looked over. Every other step goes to the
        // corners too, which keeps the reach about the same all round.
        let steps = max(1, Int((tuning.lineWidth * Double(height) / 1080 * 0.75).rounded()))
        for step in 0..<steps {
            var next: [(at: Int, least: UInt8)] = []
            for (i, least) in front {
                let x = i % width, y = i / width
                for dy in -1...1 where y + dy >= 0 && y + dy < height {
                    for dx in -1...1 where x + dx >= 0 && x + dx < width && (step % 2 == 1 || dx == 0 || dy == 0) {
                        let j = i + dy * width + dx
                        guard from[j] < 0, ink[j] >= least else { continue }
                        from[j] = from[i]
                        next.append((j, least))
                    }
                }
            }
            front = next
        }
        // How far the line reached from each of the loop's pixels. Dark
        // background touching the line (rocks, foliage) reaches further
        // in places, and a line meeting it leaves a nick: the reach is
        // taken as it mostly is along a stretch, so the edge keeps an
        // even distance from the loop as the line itself does.
        // Measured from the loop evened out: it zigzags within the line.
        let n = loop.points.count
        let middle: [CGPoint] = (0..<n).map { k in
            let near = (-4...4).map { loop.points[(k + $0 + n) % n] }
            return CGPoint(
                x: near.reduce(0) { $0 + Double($1.x) } / 9 + 0.5, y: near.reduce(0) { $0 + Double($1.y) } / 9 + 0.5
            )
        }
        // Neighbors share the line's pixels between them: each is
        // measured over its own and theirs, across the loop, each side.
        var owned = [[Int]](repeating: [], count: n)
        for i in from.indices where from[i] >= 0 { owned[Int(from[i])].append(i) }
        var across = [CGVector](repeating: .zero, count: n)
        var left = [Double](repeating: 0, count: n), right = [Double](repeating: 0, count: n)
        for k in 0..<n {
            let p = middle[k], ahead = middle[(k + 3) % n], behind = middle[(k + n - 3) % n]
            let tx = ahead.x - behind.x, ty = ahead.y - behind.y, length = (tx * tx + ty * ty).squareRoot()
            guard length > 0 else { continue }
            across[k] = CGVector(dx: -ty / length, dy: tx / length)
            for j in -3...3 {
                for i in owned[(k + j + n) % n] {
                    let d = (Double(i % width) + 0.5 - p.x) * across[k].dx + (Double(i / width) + 0.5 - p.y) * across[k].dy
                    if d > 0 { left[k] = max(left[k], d) } else { right[k] = max(right[k], -d) }
                }
            }
        }
        // A third of the way up what the stretch reached each side: what
        // the line alone reaches, below where background beside it adds.
        let stretch = 25
        func steady(_ reached: [Double], _ k: Int) -> Double {
            let around = (-stretch...stretch).map { reached[(k + $0 + n) % n] }.sorted()
            return around[around.count / 3]
        }
        // Each side's edge, evened out, as an outline drawn smooth: marked
        // pixel by pixel it would step, and the path fitted to it with it.
        let lefts = (0..<n).map { steady(left, $0) }, rights = (0..<n).map { steady(right, $0) }
        func even(_ reached: [Double], _ k: Int) -> Double { (-6...6).reduce(0) { $0 + reached[(k + $1 + n) % n] } / 13 }
        // Which side is outside: the loop's turn, as rows run down.
        var turned = 0.0
        for k in 0..<n {
            let a = loop.points[k], b = loop.points[(k + 1) % n]
            turned += Double(a.x) * Double(b.y) - Double(b.x) * Double(a.y)
        }
        let leftIsOutside = turned < 0
        func side(outside: Bool) -> [CGPoint] {
            (0..<n).map { k in
                let onLeft = outside == leftIsOutside
                let d = onLeft ? even(lefts, k) : -even(rights, k)
                return CGPoint(x: middle[k].x + across[k].dx * d, y: middle[k].y + across[k].dy * d)
            }
        }
        switch edge {
        case .withLine:
            let outer = Self.filled(side(outside: true), width: width, height: height)
            for i in values.indices where outer[i] > 0 { values[i] = 255 }
        case .withoutLine:
            let inner = Self.filled(side(outside: false), width: width, height: height)
            for i in values.indices where inner[i] == 0 { values[i] = 0 }
        case .middle:
            break
        }
        return SubjectMatte(width: width, height: height, values: values)
    }

    /// The pixels whose middles `points` go round.
    static func filled(_ points: [CGPoint], width: Int, height: Int) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: width * height)
        guard let first = points.first else { return values }
        values.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.setShouldAntialias(false)
            context.setFillColor(gray: 1, alpha: 1)
            // Rows from the top, as the picture's are.
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: Double(height) - p.y) }
            context.move(to: place(first))
            for point in points.dropFirst() { context.addLine(to: place(point)) }
            context.closePath()
            context.fillPath(using: .winding)
        }
        return values
    }

    /// The pixels `points` go round, and those they go through.
    static func filled(_ points: [SIMD2<Int32>], width: Int, height: Int) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: width * height)
        guard let first = points.first else { return values }
        values.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.setShouldAntialias(false)
            context.setFillColor(gray: 1, alpha: 1)
            // Rows from the top, as the picture's are.
            func place(_ p: SIMD2<Int32>) -> CGPoint { CGPoint(x: Double(p.x) + 0.5, y: Double(height) - Double(p.y) - 0.5) }
            context.move(to: place(first))
            for point in points.dropFirst() { context.addLine(to: place(point)) }
            context.closePath()
            context.fillPath(using: .winding)
        }
        for point in points { values[Int(point.y) * width + Int(point.x)] = 255 }
        return values
    }
}

enum OutlineFitting {
    /// The outline of the largest area of `matte`, holes left out, as a
    /// closed path in its pixels from its top left; nil when it is empty.
    static func path(around matte: SubjectMatte, tolerance: Double = 0.8) -> FreePath? {
        guard let outline = outline(of: matte), outline.count >= 8 else { return nil }
        return fitted(outline, tolerance: tolerance)
    }

    /// The edge of the largest area, a point a pixel's side, clockwise.
    static func outline(of matte: SubjectMatte) -> [CGPoint]? {
        let w = matte.width, h = matte.height, values = matte.values
        func inside(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && values[y * w + x] > 127 }
        // Along the sides between pixels, the area kept on the right.
        // Right, down, left, up.
        let steps = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        var seen = [Bool](repeating: false, count: w * h)
        var best: [CGPoint] = [], bestArea = 0.0
        for y in 0..<h {
            for x in 0..<w where inside(x, y) && !inside(x, y - 1) && !seen[y * w + x] {
                var cx = x, cy = y, way = 0
                var points: [CGPoint] = [], area = 0.0
                repeat {
                    if way == 0, cy < h { seen[cy * w + cx] = true }
                    points.append(CGPoint(x: cx, y: cy))
                    let (dx, dy) = steps[way]
                    area += Double(cx * dy - cy * dx)
                    cx += dx
                    cy += dy
                    // The two pixels ahead of the corner reached.
                    let ahead = { (turn: Int) -> Bool in
                        let (fx, fy) = steps[way], (rx, ry) = steps[(way + 1) % 4]
                        // The left one ahead, or the right one.
                        let sx = turn < 0 ? -rx : rx, sy = turn < 0 ? -ry : ry
                        return inside(cx + (fx + sx - 1) / 2, cy + (fy + sy - 1) / 2)
                    }
                    if !ahead(1) { way = (way + 1) % 4 } else if ahead(-1) { way = (way + 3) % 4 }
                } while !(cx == x && cy == y && way == 0)
                if area > bestArea {
                    bestArea = area
                    best = points
                }
            }
        }
        return best.isEmpty ? nil : best
    }

    /// A closed path of as few points as keep within `tolerance` of
    /// `outline`, with corners where it turns sharply.
    static func fitted(_ outline: [CGPoint], tolerance: Double) -> FreePath {
        let n = outline.count
        // The steps between pixels evened out.
        var smooth = outline
        for _ in 0..<2 {
            let before = smooth
            for i in 0..<n {
                let a = before[(i + n - 1) % n], b = before[i], c = before[(i + 1) % n]
                smooth[i] = CGPoint(x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4)
            }
        }
        var corners = corners(of: smooth)
        if corners.count < 2 {
            let first = corners.first ?? 0
            corners = [first, (first + n / 2) % n].sorted()
        }
        var vertices: [FreePath.Vertex] = []
        var sharp = Set(corners)
        if sharp.count == 2, self.corners(of: smooth).count < 2 { sharp = Set(self.corners(of: smooth)) }
        for (index, start) in corners.enumerated() {
            let end = corners[(index + 1) % corners.count]
            let count = (end - start + n - 1) % n + 1
            let stretch = (0...count).map { smooth[(start + $0) % n] }
            func tangent(at i: Int) -> CGVector { unit(smooth[(i + 4) % n] - smooth[(i + n - 4) % n]) }
            let out = sharp.contains(start) ? unit(stretch[min(4, count)] - stretch[0]) : tangent(at: start)
            let back = sharp.contains(end) ? unit(stretch[max(0, count - 4)] - stretch[count]) : -tangent(at: end)
            for (offset, curve) in curves(stretch, out, back, tolerance: tolerance).enumerated() {
                if offset == 0, vertices.isEmpty { vertices.append(.init(curve.p0)) }
                vertices[vertices.count - 1].outTangent = curve.c1 - curve.p0
                vertices.append(.init(curve.p3, in: curve.c2 - curve.p3))
            }
        }
        // The last ends on the first.
        if let last = vertices.last, vertices.count > 1 {
            vertices[0].inTangent = last.inTangent
            vertices.removeLast()
        }
        for i in vertices.indices { vertices[i] = rounded(vertices[i]) }
        return FreePath(vertices: vertices, closed: true)
    }

    /// The points of as few curves as keep within `tolerance` of `line`, from
    /// its first point to its last, with corners where it turns sharply.
    static func fitted(open line: [CGPoint], tolerance: Double) -> [FreePath.Vertex] {
        let n = line.count
        guard n >= 3 else { return line.map { rounded(.init($0)) } }
        var smooth = line
        for _ in 0..<2 {
            let before = smooth
            for i in 1..<(n - 1) {
                let a = before[i - 1], b = before[i], c = before[i + 1]
                smooth[i] = CGPoint(x: (a.x + 2 * b.x + c.x) / 4, y: (a.y + 2 * b.y + c.y) / 4)
            }
        }
        // As a loop there and back, its ends turn round: they aren't corners.
        let ends = [0] + corners(of: smooth).filter { $0 > 6 && $0 < n - 7 } + [n - 1]
        var vertices: [FreePath.Vertex] = [.init(smooth[0])]
        for (start, end) in zip(ends, ends.dropFirst()) {
            let stretch = Array(smooth[start...end]), last = stretch.count - 1, arm = min(4, last)
            for curve in curves(stretch, unit(stretch[arm] - stretch[0]), unit(stretch[last - arm] - stretch[last]), tolerance: tolerance) {
                vertices[vertices.count - 1].outTangent = curve.c1 - curve.p0
                vertices.append(.init(curve.p3, in: curve.c2 - curve.p3))
            }
        }
        return vertices.map(rounded)
    }

    /// `points` a pixel apart along the line through them, however far apart
    /// they were; with `closed`, back to the first.
    static func evened(_ points: [CGPoint], closed: Bool = true) -> [CGPoint] {
        guard let first = points.first else { return [] }
        var found: [CGPoint] = []
        for (a, b) in zip(points, points.dropFirst() + (closed ? [first] : [])) {
            let steps = Int(length(b - a).rounded(.up))
            for step in 0..<max(0, steps) {
                let t = Double(step) / Double(steps)
                found.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        if !closed, let last = points.last { found.append(last) }
        return found
    }

    private static func rounded(_ vertex: FreePath.Vertex) -> FreePath.Vertex {
        func tenth(_ v: CGFloat) -> CGFloat { (v * 10).rounded() / 10 }
        return FreePath.Vertex(
            CGPoint(x: tenth(vertex.point.x), y: tenth(vertex.point.y)),
            in: CGVector(dx: tenth(vertex.inTangent.dx), dy: tenth(vertex.inTangent.dy)),
            out: CGVector(dx: tenth(vertex.outTangent.dx), dy: tenth(vertex.outTangent.dy))
        )
    }

    /// Where the outline turns by more than 50° within a few pixels: the
    /// sharpest place of each such turn, in order.
    private static func corners(of points: [CGPoint]) -> [Int] {
        let n = points.count, arm = 6
        guard n > arm * 4 else { return [] }
        var turn = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let a = points[i] - points[(i + n - arm) % n], b = points[(i + arm) % n] - points[i]
            turn[i] = abs(atan2(Double(a.dx * b.dy - a.dy * b.dx), Double(a.dx * b.dx + a.dy * b.dy)))
        }
        return (0..<n).filter { i in
            guard turn[i] > 50 * .pi / 180 else { return false }
            for k in 1...arm {
                if turn[(i + n - k) % n] >= turn[i] || turn[(i + k) % n] > turn[i] { return false }
            }
            return true
        }
    }

    // MARK: Curves

    private struct Curve {
        var p0: CGPoint, c1: CGPoint, c2: CGPoint, p3: CGPoint
    }

    /// Cubic curves along `points` from one end to the other, leaving
    /// along `out` and arriving from `back` (Schneider's fitting): one
    /// where one does, or else split where it is furthest off.
    private static func curves(_ points: [CGPoint], _ out: CGVector, _ back: CGVector, tolerance: Double) -> [Curve] {
        let last = points.count - 1
        let span = length(points[last] - points[0])
        guard last > 1 else {
            return [Curve(p0: points[0], c1: points[0] + out * (span / 3), c2: points[last] + back * (span / 3), p3: points[last])]
        }
        var along = [0.0]
        for i in 1...last { along.append(along[i - 1] + length(points[i] - points[i - 1])) }
        guard let total = along.last, total > 0 else {
            return [Curve(p0: points[0], c1: points[0], c2: points[last], p3: points[last])]
        }
        var t = along.map { $0 / total }
        var worst = (at: last / 2, off: Double.infinity)
        for _ in 0..<5 {
            let curve = curve(points, t, out, back)
            worst = furthest(points, t, curve)
            if worst.off <= tolerance * tolerance { return [curve] }
            if worst.off > tolerance * tolerance * 16 { break }
            // Each point again at the curve's nearest.
            for i in 1..<last { t[i] = nearer(points[i], curve, t[i]) }
        }
        let split = min(max(worst.at, 1), last - 1)
        let reach = min(4, split, last - split)
        var middle = unit(points[split + reach] - points[split - reach])
        if middle == .zero { middle = unit(points[last] - points[0]) }
        return curves(Array(points[0...split]), out, -middle, tolerance: tolerance)
            + curves(Array(points[split...last]), middle, back, tolerance: tolerance)
    }

    private static func curve(_ points: [CGPoint], _ t: [Double], _ out: CGVector, _ back: CGVector) -> Curve {
        let p0 = points[0], p3 = points[points.count - 1]
        var c00 = 0.0, c01 = 0.0, c11 = 0.0, x0 = 0.0, x1 = 0.0
        for (point, t) in zip(points, t) {
            let s = 1 - t, b0 = s * s * s, b1 = 3 * t * s * s, b2 = 3 * t * t * s, b3 = t * t * t
            let a1 = out * b1, a2 = back * b2
            c00 += dot(a1, a1)
            c01 += dot(a1, a2)
            c11 += dot(a2, a2)
            let rest = CGVector(
                dx: point.x - p0.x * (b0 + b1) - p3.x * (b2 + b3), dy: point.y - p0.y * (b0 + b1) - p3.y * (b2 + b3)
            )
            x0 += dot(a1, rest)
            x1 += dot(a2, rest)
        }
        let span = length(p3 - p0), determinant = c00 * c11 - c01 * c01
        var a = 0.0, b = 0.0
        if abs(determinant) > 1e-9 {
            a = (x0 * c11 - x1 * c01) / determinant
            b = (c00 * x1 - c01 * x0) / determinant
        }
        // Handles that run backward or far past the ends make loops.
        let limit = 3 * max(span, 1)
        if a < span * 1e-3 || b < span * 1e-3 || a > limit || b > limit {
            a = span / 3
            b = span / 3
        }
        return Curve(p0: p0, c1: p0 + out * a, c2: p3 + back * b, p3: p3)
    }

    private static func furthest(_ points: [CGPoint], _ t: [Double], _ curve: Curve) -> (at: Int, off: Double) {
        var worst = (at: points.count / 2, off: 0.0)
        for i in 1..<(points.count - 1) {
            let d = points[i] - FreePath.bezier(curve.p0, curve.c1, curve.c2, curve.p3, t[i]), off = dot(d, d)
            if off > worst.off { worst = (i, off) }
        }
        return worst
    }

    /// A step of Newton's method toward the curve's nearest place.
    private static func nearer(_ point: CGPoint, _ c: Curve, _ t: Double) -> Double {
        let d = FreePath.bezier(c.p0, c.c1, c.c2, c.p3, t) - point, s = 1 - t
        let a = c.c1 - c.p0, b = c.c2 - c.c1, e = c.p3 - c.c2
        let first = CGVector(
            dx: 3 * (a.dx * s * s + 2 * b.dx * s * t + e.dx * t * t), dy: 3 * (a.dy * s * s + 2 * b.dy * s * t + e.dy * t * t)
        )
        let second = CGVector(
            dx: 6 * ((b.dx - a.dx) * s + (e.dx - b.dx) * t), dy: 6 * ((b.dy - a.dy) * s + (e.dy - b.dy) * t)
        )
        let under = dot(first, first) + dot(d, second)
        guard abs(under) > 1e-9 else { return t }
        return min(1, max(0, t - dot(d, first) / under))
    }

    private static func dot(_ a: CGVector, _ b: CGVector) -> Double { Double(a.dx * b.dx + a.dy * b.dy) }
    private static func length(_ v: CGVector) -> Double { hypot(Double(v.dx), Double(v.dy)) }

    private static func unit(_ v: CGVector) -> CGVector {
        let l = length(v)
        return l > 0 ? v / l : .zero
    }
}
