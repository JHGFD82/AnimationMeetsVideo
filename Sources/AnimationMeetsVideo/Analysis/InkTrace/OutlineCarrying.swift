import CoreGraphics
import Foundation

/// Where an outline traced on one drawing has gone in the next (see
/// docs/mask-designer.md, "Following a line"): near enough for
/// `InkTrace.loop` to find the lines there. What is just inside the
/// outline is looked for in the next drawing, a stretch at a time: the
/// object keeps its colors as it moves, where the background beside it
/// needn't. First each stretch by itself, for how the object as a whole
/// moved, turned and grew; then each again near where that puts it, for
/// limbs and hair that went their own way.
enum OutlineCarrying {
    /// The share of a carried loop that has to lie on a line for it to be
    /// offered whole.
    static let sure = 0.93

    /// `outline`, round `inside` in `old`, as it lies in `new`: both
    /// pictures the same size.
    static func carried(_ outline: [CGPoint], inside: SubjectMatte, from old: SubjectPicture, to new: SubjectPicture) -> [CGPoint] {
        guard old.width == new.width, old.height == new.height, inside.width == old.width, inside.height == old.height else { return outline }
        // At half size, which is enough to be within reach of the lines.
        let before = Small(old), after = Small(new)
        let stations = InkTrace.stations(along: outline, every: Double(old.scaled(24)))
        guard stations.count >= 6 else { return outline }
        let far = old.scaled(100), near = old.scaled(40)
        var patches: [Patch?] = [Patch?](repeating: nil, count: stations.count)
        var moves = [CGVector?](repeating: nil, count: stations.count)
        for i in stations.indices {
            patches[i] = Patch(at: stations[i], inside: inside, of: before, reach: old.scaled(16))
        }
        let spread = patches
        let found = Spread.map(stations.count) { i in
            spread[i]?.found(in: after, near: .zero, reach: far, holding: 0)
        }
        moves = found
        let whole = Motion(from: stations, moves: moves, slack: Double(old.scaled(7)))
        let settled = Spread.map(stations.count) { i -> CGVector in
            let expected = whole.move(of: stations[i])
            return spread[i]?.found(in: after, near: expected, reach: near, holding: 0.35) ?? expected
        }
        // A stretch that went off alone is one mistaken: the middle of it
        // and the two either side.
        let n = stations.count
        return stations.indices.map { i in
            let around = (-2...2).map { settled[(i + $0 + n) % n] }
            let move = CGVector(dx: around.map(\.dx).sorted()[2], dy: around.map(\.dy).sorted()[2])
            var point = stations[i] + move
            // What the frame's edge cut off it still does.
            let w = CGFloat(old.width), h = CGFloat(old.height), at = stations[i]
            if at.x < 3 { point.x = min(point.x, 0) }
            if at.x > w - 4 { point.x = max(point.x, w - 1) }
            if at.y < 3 { point.y = min(point.y, 0) }
            if at.y > h - 4 { point.y = max(point.y, h - 1) }
            return point
        }
    }

    /// A picture at half its size each way: blue, green and red in turn.
    private struct Small: Sendable {
        let width: Int, height: Int
        var values: [Int16]

        init(_ picture: SubjectPicture) {
            width = picture.width / 2
            height = picture.height / 2
            values = [Int16](repeating: 0, count: width * height * 3)
            let row = picture.width * 4
            for y in 0..<height {
                for x in 0..<width {
                    let at = y * 2 * row + x * 8, to = (y * width + x) * 3
                    for c in 0..<3 {
                        values[to + c] = Int16((Int(picture.pixels[at + c]) + Int(picture.pixels[at + 4 + c])
                            + Int(picture.pixels[at + row + c]) + Int(picture.pixels[at + row + 4 + c])) / 4)
                    }
                }
            }
        }
    }

    /// The picture round a point of the outline, on its inner side.
    private struct Patch: Sendable {
        var samples: [(x: Int, y: Int, b: Int16, g: Int16, r: Int16)] = []

        /// Nil where too little of the object is beside the point.
        init?(at point: CGPoint, inside: SubjectMatte, of picture: Small, reach: Int) {
            let cx = Int(point.x) / 2, cy = Int(point.y) / 2
            for y in stride(from: cy - reach, through: cy + reach, by: 2) {
                for x in stride(from: cx - reach, through: cx + reach, by: 2) {
                    guard x >= 0, y >= 0, x < picture.width, y < picture.height, inside.values[y * 2 * inside.width + x * 2] > 127 else { continue }
                    let at = (y * picture.width + x) * 3
                    samples.append((x, y, picture.values[at], picture.values[at + 1], picture.values[at + 2]))
                }
            }
            if samples.count < 16 { return nil }
        }

        /// How far the patch has moved, within `reach` each way of `near`,
        /// `holding` it there by so much a pixel; nil when it could be
        /// anywhere, or nowhere is like it.
        func found(in picture: Small, near: CGVector, reach: Int, holding: Double) -> CGVector? {
            let mx = Int((near.dx / 2).rounded()), my = Int((near.dy / 2).rounded())
            var best = (dx: mx, dy: my, off: Double.infinity)
            func off(_ dx: Int, _ dy: Int, least: Double) -> Double {
                var sum = 0, count = 0
                let limit = least.isFinite ? Int(least * Double(samples.count)) : .max
                for s in samples {
                    let x = s.x + dx, y = s.y + dy
                    guard x >= 0, y >= 0, x < picture.width, y < picture.height else { continue }
                    let at = (y * picture.width + x) * 3
                    sum += Int(abs(picture.values[at] - s.b)) + Int(abs(picture.values[at + 1] - s.g)) + Int(abs(picture.values[at + 2] - s.r))
                    count += 1
                    if sum > limit { return .infinity }
                }
                guard count * 2 > samples.count else { return .infinity }
                return Double(sum) / Double(count) + holding * hypot(Double(dx - mx), Double(dy - my))
            }
            let half = reach / 2
            // Nearest first, so of places alike the nearer is taken.
            var step = 2
            var center = (mx, my), range = half
            while step >= 1 {
                for dy in stride(from: center.1 - range, through: center.1 + range, by: step) {
                    for dx in stride(from: center.0 - range, through: center.0 + range, by: step) {
                        let found = off(dx, dy, least: best.off)
                        if found < best.off { best = (dx, dy, found) }
                    }
                }
                center = (best.dx, best.dy)
                range = 2
                step -= 1
            }
            guard best.off < 90 else { return nil }
            return CGVector(dx: best.dx * 2, dy: best.dy * 2)
        }
    }

    /// How the object moved as a whole: shifted, turned and scaled, by the
    /// moves of the most stretches that agree.
    private struct Motion: Sendable {
        // x' = a x - b y + tx, y' = b x + a y + ty
        var a = 1.0, b = 0.0, tx = 0.0, ty = 0.0

        init(from points: [CGPoint], moves: [CGVector?], slack: Double) {
            let known = zip(points, moves).compactMap { point, move in move.map { (point, point + $0) } }
            guard known.count >= 4 else { return }
            var best = Motion(), most = -1
            // Every pair some way apart, up to a few thousand of them.
            let step = max(1, known.count / 60)
            for i in stride(from: 0, to: known.count, by: step) {
                for j in stride(from: i + step, to: known.count, by: step) {
                    guard let tried = Motion(known[i], known[j]) else { continue }
                    let agree = known.reduce(0) { $0 + (tried.off($1) < slack ? 1 : 0) }
                    if agree > most { (best, most) = (tried, agree) }
                }
            }
            self = Motion(fitting: known.filter { best.off($0) < slack }) ?? best
        }

        private init() {}

        private init?(_ p: (CGPoint, CGPoint), _ q: (CGPoint, CGPoint)) {
            guard hypot(Double(p.0.x - q.0.x), Double(p.0.y - q.0.y)) > 80 else { return nil }
            self.init(fitting: [p, q])
            // Drawings beside each other don't grow or turn more.
            guard (0.75...1.33).contains(hypot(a, b)), abs(atan2(b, a)) < 0.5 else { return nil }
        }

        /// By least squares.
        private init?(fitting pairs: [(CGPoint, CGPoint)]) {
            guard pairs.count >= 2 else { return nil }
            let n = Double(pairs.count)
            var mx = 0.0, my = 0.0, nx = 0.0, ny = 0.0
            for (p, q) in pairs {
                mx += Double(p.x) / n
                my += Double(p.y) / n
                nx += Double(q.x) / n
                ny += Double(q.y) / n
            }
            var under = 0.0, c = 0.0, s = 0.0
            for (p, q) in pairs {
                let x = Double(p.x) - mx, y = Double(p.y) - my, u = Double(q.x) - nx, v = Double(q.y) - ny
                under += x * x + y * y
                c += x * u + y * v
                s += x * v - y * u
            }
            guard under > 1 else { return nil }
            a = c / under
            b = s / under
            tx = nx - a * mx + b * my
            ty = ny - b * mx - a * my
        }

        func move(of p: CGPoint) -> CGVector {
            let x = Double(p.x), y = Double(p.y)
            return CGVector(dx: a * x - b * y + tx - x, dy: b * x + a * y + ty - y)
        }

        func off(_ pair: (CGPoint, CGPoint)) -> Double {
            let went = pair.0 + move(of: pair.0)
            return hypot(Double(went.x - pair.1.x), Double(went.y - pair.1.y))
        }
    }

    /// Work on each of a number of things at once.
    private enum Spread {
        static func map<Value: Sendable>(_ count: Int, _ work: @Sendable (Int) -> Value) -> [Value] {
            nonisolated(unsafe) var made = [Value?](repeating: nil, count: count)
            made.withUnsafeMutableBufferPointer { buffer in
                nonisolated(unsafe) let buffer = buffer
                DispatchQueue.concurrentPerform(iterations: count) { buffer[$0] = work($0) }
            }
            return made.map { $0! }
        }
    }
}
