import CoreGraphics
import Foundation

/// Moves an outline drawn by hand onto the drawn lines it was meant for
/// (see docs/mask-designer.md, "Snapping a mask to lines"). `InkTrace` goes
/// round a line that is there all the way; a mask drawn with the pen keeps
/// to one along some stretches and cuts across, or runs past the frame, on
/// others, so here each stretch is told apart: one with a line beside it
/// moves to that line's edge, and the rest stays as it was drawn.
struct LineSnapping {
    /// Where on a line the outline is put.
    enum Side: Sendable {
        /// The line is inside the outline.
        case around
        case middle
        /// The line is outside it.
        case within
    }

    struct Snapped: Equatable, Sendable {
        var path: FreePath
        /// How much of the outline that is in the frame was put on lines,
        /// 0...1.
        var onLine: Double
        /// How well it fit them, 0...1: the same, less for having been
        /// farther off.
        var fit: Double
        /// The farthest it was moved, in pixels.
        var farthest: Double
    }

    let trace: InkTrace
    private let luma: [UInt8]

    init(_ picture: SubjectPicture, tuning: InkTrace.Tuning) {
        trace = InkTrace(picture, tuning: tuning)
        luma = picture.pixels.withUnsafeBufferPointer { pixels in
            (0..<(picture.width * picture.height)).map { i in
                UInt8((Int(pixels[i * 4 + 2]) * 54 + Int(pixels[i * 4 + 1]) * 183 + Int(pixels[i * 4]) * 19) >> 8)
            }
        }
    }

    /// `path`, closed and in the picture's pixels, with each stretch that
    /// has a line within `reach` on it. Nil when none has. Where it would
    /// cross itself, as between two fingers, lines are looked for nearer just
    /// there, and in the end it stays as drawn there: one such place is no
    /// reason to let go of the lines found all round the rest.
    func snapped(_ path: FreePath, reach: Double, side: Side) -> Snapped? {
        guard path.encloses else { return nil }
        let drawn = Self.crossings(of: path)
        var samples = Self.samples(of: path, near: reach)
        guard samples.count >= 16 else { return nil }
        for round in 1...Self.rounds {
            guard let found = tried(path, samples, reach: reach, side: side) else { return nil }
            let crossings = Self.crossings(of: found.path)
            if crossings.count <= drawn.count { return found }
            // One it was drawn with isn't the search's doing.
            let made = crossings.filter { at in !drawn.contains { TraceTool.distance($0, at) < reach } }
            Self.narrow(&samples, about: made.isEmpty ? crossings : made, within: max(8, reach / 2) * Double(round))
        }
        return nil
    }

    /// How often an outline that crosses itself is looked for again, farther
    /// about each crossing every time.
    private static let rounds = 16

    /// Halves how far the samples by `places` may be moved, and keeps those
    /// as drawn that are left hardly any way.
    private static func narrow(_ samples: inout [Sample], about places: [CGPoint], within radius: Double) {
        for i in samples.indices where places.contains(where: { TraceTool.distance($0, samples[i].point) <= radius }) {
            samples[i].back /= 2
            samples[i].on /= 2
            samples[i].endsTip = false
            if max(samples[i].back, samples[i].on) < 2 { samples[i].isKept = true }
        }
    }

    /// Where an outline crosses itself, but for loops too small to see.
    static func crossings(of path: FreePath) -> [CGPoint] {
        let points = samples(of: path, near: 1, every: 3).map(\.point), n = points.count
        guard n >= 8 else { return [] }
        func side(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double { Double((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) }
        var squares: [SIMD2<Int32>: [Int]] = [:], found: [CGPoint] = []
        func square(_ p: CGPoint) -> SIMD2<Int32> { SIMD2(Int32((p.x / 8).rounded(.down)), Int32((p.y / 8).rounded(.down))) }
        for i in 0..<n { squares[square(points[i]), default: []].append(i) }
        for i in 0..<n {
            let a = points[i], b = points[(i + 1) % n], at = square(a)
            for dy in Int32(-1)...1 {
                for dx in Int32(-1)...1 {
                    for j in squares[SIMD2(at.x + dx, at.y + dy)] ?? [] where j > i && min(j - i, n - j + i) > 3 {
                        let c = points[j], d = points[(j + 1) % n]
                        if (side(a, b, c) < 0) != (side(a, b, d) < 0), (side(c, d, a) < 0) != (side(c, d, b) < 0) { found.append(a) }
                    }
                }
            }
        }
        return found
    }

    private func tried(_ path: FreePath, _ samples: [Sample], reach: Double, side: Side) -> Snapped? {
        let offsets = follow(samples, reach: Int(reach.rounded(.up)))
        guard offsets.contains(where: { $0 != nil }) else { return nil }
        let outward = Self.turnsRight(samples.map(\.point)) ? 1.0 : -1.0
        let (places, on) = tipped(samples, edges(samples, offsets, side: side, outward: outward), on: offsets.map { $0 != nil }, reach: reach, side: side)
        let shown = samples.indices.filter { isInside(samples[$0].point) }
        let onLine = shown.isEmpty ? 1 : Double(shown.count { on[$0] }) / Double(shown.count)
        let farthest = samples.indices.compactMap { i in places[i].map { TraceTool.distance($0, samples[i].point) } }.max() ?? 0
        guard let made = Self.rebuilt(path, samples, places, on: on) else { return nil }
        let near = shown.reduce(0.0) { sum, i in sum + (offsets[i].map { 1 - abs(Double($0)) / reach } ?? 0) }
        return Snapped(path: made, onLine: onLine, fit: shown.isEmpty ? 0 : near / Double(shown.count), farthest: farthest)
    }

    // MARK: Along the outline

    /// A place on the outline as drawn, about a pixel from the next.
    private struct Sample {
        var point: CGPoint
        /// To the left of the way the outline goes, as rows run down.
        var normal: CGVector
        var segment: Int
        var t: Double
        /// By a corner it was drawn with, where it may leave a line for good.
        var isCorner = false
        /// How far across it may be moved each way, in pixels: not past the
        /// middle of a mask narrower there than the reach, to its other side.
        var back = 0, on = 0
        /// Whether a thin tip drawn here may be put where its lines end; not
        /// where that made the outline cross itself.
        var endsTip = true
        /// Left as drawn, whatever lines are near.
        var isKept = false
    }

    private static func samples(of path: FreePath, near reach: Double, every: Double = 1) -> [Sample] {
        var found: [Sample] = []
        for index in 0..<path.segmentCount {
            // Close together along the curve, then a pixel apart.
            let (p0, c1, c2, p3) = path.segment(index)
            let rough = (c1 - p0).length + (c2 - c1).length + (p3 - c2).length
            let steps = max(2, Int(rough) * 2)
            var last = p0, along = every
            for step in 0..<steps {
                let t = Double(step) / Double(steps), at = path.point(onSegment: index, at: t)
                along += Double((at - last).length)
                last = at
                if along >= every {
                    found.append(Sample(point: at, normal: .zero, segment: index, t: t))
                    along = 0
                }
            }
        }
        // Across a stretch either side, so at a corner drawn sharp they fan
        // out rather than jump.
        let n = found.count, arm = min(n / 4, max(3, Int(reach / 3)))
        guard n >= 16, every == 1 else { return found }
        let points = found.map(\.point)
        for i in 0..<n {
            let way = points[(i + arm) % n] - points[(i + n - arm) % n], length = way.length
            found[i].normal = length > 0 ? CGVector(dx: -way.dy / length, dy: way.dx / length) : CGVector(dx: 0, dy: 0)
        }
        for i in 0..<n where found[i].segment != found[(i + n - 1) % n].segment {
            let into = points[i] - points[(i + n - 4) % n], on = points[(i + 4) % n] - points[i]
            guard abs(atan2(into.dx * on.dy - into.dy * on.dx, into.dx * on.dx + into.dy * on.dy)) > 0.6 else { continue }
            for k in -2...2 { found[(i + k + n) % n].isCorner = true }
        }
        // What else of the outline is across from each, by squares of it.
        let side = max(8, reach), far = Int(reach.rounded(.up))
        var squares: [SIMD2<Int32>: [Int]] = [:]
        func square(_ p: CGPoint) -> SIMD2<Int32> { SIMD2(Int32((Double(p.x) / side).rounded(.down)), Int32((Double(p.y) / side).rounded(.down))) }
        for i in stride(from: 0, to: n, by: 2) { squares[square(points[i]), default: []].append(i) }
        for i in 0..<n {
            var back = 2 * reach, on = 2 * reach
            let at = square(points[i]), normal = found[i].normal
            for dy in Int32(-2)...2 {
                for dx in Int32(-2)...2 {
                    for j in squares[SIMD2(at.x + dx, at.y + dy)] ?? [] {
                        let to = points[j] - points[i], across = Double(to.dx * normal.dx + to.dy * normal.dy)
                        guard abs(Double(to.dx * normal.dy - to.dy * normal.dx)) <= 2, abs(across) > 2 else { continue }
                        if across < 0 { back = min(back, -across) } else { on = min(on, across) }
                    }
                }
            }
            found[i].back = min(far, Int(back * 0.45))
            found[i].on = min(far, Int(on * 0.45))
        }
        return found
    }

    private static func turnsRight(_ points: [CGPoint]) -> Bool {
        var area = 0.0
        for (a, b) in zip(points, points.dropFirst() + points.prefix(1)) { area += Double(a.x * b.y - b.x * a.y) }
        // Clockwise as seen: the left of its way, by the normals here, is in.
        return area < 0
    }

    private func isInside(_ point: CGPoint) -> Bool {
        point.x >= 2 && point.y >= 2 && point.x < Double(trace.width - 2) && point.y < Double(trace.height - 2)
    }

    // MARK: Finding the line

    /// What leaving the outline as drawn costs a pixel, beside a sure line's
    /// nothing and no line's `4`.
    private static let free: Float = 1
    /// What going from one to the other costs: a line crossed, or passed for
    /// a few pixels, isn't one the outline was drawn along.
    private static let change: Float = 14
    /// The same at a corner drawn: where one is put is where a line is left.
    private static let changeAtCorner: Float = 2
    /// What a line costs more for each pixel it goes nearer or away: one
    /// that goes another way than the outline isn't its own.
    private static let slant: Float = 0.8

    /// How far across from each sample the line it goes with is, nil where
    /// there is none: the cheapest choice for the whole way round, in which a
    /// line goes on from pixel to pixel.
    private func follow(_ samples: [Sample], reach: Int) -> [Int?] {
        let n = samples.count, width = 2 * reach + 1, none = width
        func lineCost(_ sample: Sample, _ d: Int) -> Float {
            guard !sample.isKept, d >= -sample.back, d <= sample.on else { return 20 }
            let at = CGPoint(x: sample.point.x + sample.normal.dx * Double(d), y: sample.point.y + sample.normal.dy * Double(d))
            guard isInside(at) else { return 20 }
            let off = 1 - Float(trace.line[Int(at.y) * trace.width + Int(at.x)]) / 255, far = Float(d) / Float(reach)
            return 4 * off * off + 0.5 * far * far
        }
        // Twice round, so where it begins is as settled as the rest.
        let count = 2 * n
        var cost = [Float](repeating: 0, count: width + 1)
        var from = [Int16](repeating: 0, count: count * (width + 1))
        for step in 0..<count {
            let sample = samples[step % n]
            let change = sample.isCorner ? Self.changeAtCorner : Self.change
            var next = cost
            let best = (0..<width).min { cost[$0] < cost[$1] } ?? 0
            let row = step * (width + 1)
            for k in 0..<width {
                var least = cost[k], came = k
                for other in [k - 1, k + 1] where other >= 0 && other < width && cost[other] + Self.slant < least { (least, came) = (cost[other] + Self.slant, other) }
                if cost[none] + change < least { (least, came) = (cost[none] + change, none) }
                next[k] = least + lineCost(sample, k - reach)
                from[row + k] = Int16(came)
            }
            let leaves = cost[best] + change < cost[none]
            next[none] = (leaves ? cost[best] + change : cost[none]) + Self.free
            from[row + none] = Int16(leaves ? best : none)
            let least = next.min() ?? 0
            cost = next.map { $0 - least }
        }
        var state = (0...width).min { cost[$0] < cost[$1] } ?? none
        var found = [Int?](repeating: nil, count: n)
        for step in stride(from: count - 1, through: 0, by: -1) {
            // The middle of the two rounds.
            if step >= n / 2, step < n / 2 + n { found[step % n] = state == none ? nil : state - reach }
            state = Int(from[step * (width + 1) + state])
        }
        return found
    }

    // MARK: The line's edge

    private func brightness(_ point: CGPoint) -> Double {
        let x = min(max(Double(point.x) - 0.5, 0), Double(trace.width - 1)), y = min(max(Double(point.y) - 0.5, 0), Double(trace.height - 1))
        let x0 = Int(x), y0 = Int(y), x1 = min(x0 + 1, trace.width - 1), y1 = min(y0 + 1, trace.height - 1), u = x - Double(x0), v = y - Double(y0)
        func at(_ x: Int, _ y: Int) -> Double { Double(luma[y * trace.width + x]) }
        return (at(x0, y0) * (1 - u) + at(x1, y0) * u) * (1 - v) + (at(x0, y1) * (1 - u) + at(x1, y1) * u) * v
    }

    /// Where the outline goes at each sample on a line. The line's far edge
    /// is where what is beyond it begins; where something as dark touches it
    /// there, that is as far from its near edge as the line is wide about
    /// there.
    private func edges(_ samples: [Sample], _ offsets: [Int?], side: Side, outward: Double) -> Edges {
        let n = samples.count, widest = max(3, trace.tuning.lineWidth * Double(trace.height) / 1080), step = 0.25
        // Toward what the outline leaves out of the line's own picture.
        let beyond = side == .within ? -outward : outward
        var core = [Double?](repeating: nil, count: n), near = core, far = core
        for i in 0..<n {
            guard let offset = offsets[i] else { continue }
            let sample = samples[i]
            func shade(_ d: Double) -> Double {
                brightness(CGPoint(x: sample.point.x + sample.normal.dx * d, y: sample.point.y + sample.normal.dy * d))
            }
            // The darkest place by where the line was followed.
            var at = Double(offset), darkest = Double.infinity
            for k in -10...10 {
                let d = Double(offset) + Double(k) * step, value = shade(d) + abs(Double(k)) * 0.5
                if value < darkest { (at, darkest) = (d, value) }
            }
            darkest = shade(at)
            core[i] = at
            /// How far to where it is `share` of the way from the line's
            /// darkness to what is past it.
            func edge(_ way: Double, _ share: Double) -> Double? {
                let reach = Int(widest / step)
                var passed: [Double] = [], brightest = darkest
                for k in 1...reach {
                    let value = shade(at + way * Double(k) * step)
                    passed.append(value)
                    brightest = max(brightest, value)
                    // Past the line's own edge the picture may go on to
                    // change; what is right beside it is what counts.
                    if brightest - darkest > 30, value < brightest - 6 || k > 8 && value - passed[k - 8] < 4 { break }
                }
                guard brightest - darkest >= Double(trace.tuning.faintest) * 0.7 else { return nil }
                let least = darkest + (brightest - darkest) * share
                return passed.firstIndex { $0 >= least }.map { Double($0 + 1) * step }
            }
            near[i] = edge(-beyond, 0.5)
            far[i] = edge(beyond, 0.35)
        }
        let stretch = 25
        func typical(_ i: Int) -> Double? {
            let around = (-stretch...stretch).compactMap { k -> Double? in
                let j = (i + k + n) % n
                return near[j].flatMap { a in far[j].map { a + $0 } }
            }.sorted()
            return around.count >= 5 ? around[around.count / 2] : nil
        }
        var put = [Double?](repeating: nil, count: n)
        for i in 0..<n {
            guard let at = core[i] else { continue }
            if side == .middle {
                put[i] = at
            } else if let near = near[i], let width = typical(i), far[i].map({ $0 + near > width * 1.5 }) ?? true {
                put[i] = at + beyond * (width - near)
            } else {
                put[i] = at + beyond * (far[i] ?? 0)
            }
        }
        for i in 0..<n { put[i] = put[i].map { min(max($0, -Double(samples[i].back) - 1), Double(samples[i].on) + 1) } }
        // Evened out along the line: a pixel's own noise isn't the drawing, nor
        // is a jog of a few pixels where another line meets it.
        func middle(_ i: Int, _ arm: Int) -> Double? {
            let around = (-arm...arm).compactMap { put[(i + $0 + n) % n] }.sorted()
            return around.isEmpty ? nil : around[around.count / 2]
        }
        let evened = (0..<n).map { i -> Double? in
            guard put[i] != nil, let near = middle(i, 3), let wide = middle(i, 14) else { return nil }
            return abs(near - wide) > 2.5 && !samples[i].isCorner ? wide : near
        }
        var places = (0..<n).map { i -> CGPoint? in
            guard evened[i] != nil else { return nil }
            var sum = 0.0, weight = 0.0
            for k in -3...3 {
                guard let value = evened[(i + k + n) % n] else { continue }
                let w = Double(4 - abs(k))
                sum += value * w
                weight += w
            }
            let d = sum / weight, sample = samples[i]
            return CGPoint(x: sample.point.x + sample.normal.dx * d, y: sample.point.y + sample.normal.dy * d)
        }
        // Inside a tight turn the ways across meet, and the line would go
        // back over itself: what goes back is left out.
        for i in 0..<n {
            guard let at = places[i], let last = (1...6).lazy.compactMap({ places[(i + n - $0) % n] }).first else { continue }
            let way = CGVector(dx: samples[i].normal.dy, dy: -samples[i].normal.dx), went = at - last
            if way.dx * went.dx + way.dy * went.dy < 0 { places[i] = nil }
        }
        let middles = (0..<n).map { i in
            core[i].map { CGPoint(x: samples[i].point.x + samples[i].normal.dx * $0, y: samples[i].point.y + samples[i].normal.dy * $0) }
        }
        return Edges(places: places, middles: middles)
    }

    /// Where the outline goes at each sample on a line, and the line's middle
    /// there.
    private struct Edges {
        var places: [CGPoint?]
        var middles: [CGPoint?]
    }

    // MARK: Thin tips

    /// How far from a tip, along the outline, its sides are taken from, with
    /// a reach under 32.
    private static let arms = [12, 18, 26, 36]
    /// The cosine of the widest a tip may be: some 60 degrees.
    private static let widestTip = 0.5
    /// How badly the best end may fit and still be a tip.
    private static let worstTip = 0.34

    /// `found` with each thin tip put where its lines end. The search across
    /// the outline can't find that: toward a tip its two lines run together,
    /// what is across from one is the other, and how far the tip is off is
    /// along them. So from where each side is on its line, the end is looked
    /// for that both go straight to with ink all the way and none beyond: a
    /// band beside the tip goes on past any end, and the tip isn't put on it.
    private func tipped(_ samples: [Sample], _ found: Edges, on: [Bool], reach: Double, side: Side) -> ([CGPoint?], [Bool]) {
        let n = samples.count
        var places = found.places, on = on
        func sharpness(_ i: Int, _ arm: Int) -> Double {
            let a = samples[(i + n - arm) % n].point - samples[i].point, b = samples[(i + arm) % n].point - samples[i].point
            let long = a.length * b.length
            return long > 0 ? Double(a.dx * b.dx + a.dy * b.dy) / Double(long) : -1
        }
        guard n > 80 else { return (places, on) }
        let sharp = (0..<n).map { sharpness($0, 10) }
        // As far apart as the reach goes, for a larger picture's tips.
        let arms = Self.arms.map { $0 * max(1, Int(reach / 16)) }.filter { $0 * 2 < n / 2 }
        for tip in 0..<n where sharp[tip] > Self.widestTip && samples[tip].endsTip && isInside(samples[tip].point) {
            guard (1...10).allSatisfy({ sharp[(tip + n - $0) % n] < sharp[tip] && sharp[(tip + $0) % n] <= sharp[tip] }) else { continue }
            var best: (cost: Double, from: Int, to: Int, end: CGPoint)?
            for back in arms {
                for ahead in arms where max(back, ahead) <= 2 * min(back, ahead) {
                    let from = (tip + n - back) % n, to = (tip + ahead) % n
                    guard let a = found.middles[from], let b = found.middles[to], on[from], on[to] else { continue }
                    guard let end = end(from: a, b, near: samples[tip].point, reach: reach) else { continue }
                    if end.cost < best?.cost ?? Self.worstTip { best = (end.cost, from, to, end.at) }
                }
            }
            guard let best, let a = found.middles[best.from], let b = found.middles[best.to] else { continue }
            put(best.end, from: (best.from, a), to: (best.to, b), tip: tip, samples, found, side: side, &places, &on)
        }
        return (places, on)
    }

    /// How sure a line is there, 0...1, by the surest pixel within one of it.
    private func ink(_ point: CGPoint) -> Double {
        let x = Int(point.x), y = Int(point.y)
        guard x >= 1, y >= 1, x < trace.width - 1, y < trace.height - 1 else { return 0 }
        var most: UInt8 = 0
        for dy in -1...1 { for dx in -1...1 { most = max(most, trace.line[(y + dy) * trace.width + x + dx]) } }
        return Double(most) / 255
    }

    /// The best place for a tip drawn at `drawn` whose sides are on their
    /// lines at `a` and `b`; nil when none is good enough.
    private func end(from a: CGPoint, _ b: CGPoint, near drawn: CGPoint, reach: Double) -> (at: CGPoint, cost: Double)? {
        let base = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), out = drawn - base, far = out.length
        guard far > 4 else { return nil }
        let axis = out / far, across = CGVector(dx: -axis.dy, dy: axis.dx), wide = Int(reach.rounded())
        var best: (at: CGPoint, cost: Double)?
        /// What the end being `u` pixels on from the drawn tip and `v` across
        /// costs, or nil where there is no line or it costs more than `most`.
        func tried(_ u: Int, _ v: Int, most: Double) -> (at: CGPoint, cost: Double)? {
            let off = Double(u * u + v * v) / (reach * reach)
            guard Double(far) + Double(u) > 5, off <= 1 else { return nil }
            let at = CGPoint(
                x: drawn.x + axis.dx * Double(u) + across.dx * Double(v), y: drawn.y + axis.dy * Double(u) + across.dy * Double(v)
            )
            let ahead = at - base, long = Double(ahead.length)
            guard ink(at) > 0.3, long > 0 else { return nil }
            var cost = 0.25 * off
            // Ink that goes on, whichever way, isn't at its end.
            var beyond = 0.0
            for turn in [-0.6, -0.3, 0, 0.3, 0.6] {
                let dx = (ahead.dx * cos(turn) - ahead.dy * sin(turn)) / long, dy = (ahead.dx * sin(turn) + ahead.dy * cos(turn)) / long
                beyond = max(beyond, [3.0, 4.5, 6].reduce(0) { $0 + ink(CGPoint(x: at.x + dx * $1, y: at.y + dy * $1)) } / 3)
            }
            cost += beyond
            for from in [a, b] {
                guard cost < most else { return nil }
                let way = at - from, long = Double(way.length)
                guard long > 4, Double(way.dx * axis.dx + way.dy * axis.dy) > 0.7 * long else { return nil }
                let steps = max(4, Int(long / 1.5))
                cost += (0..<steps).reduce(0.0) { sum, k in
                    let t = Double(k) / Double(steps), missing = 1 - ink(CGPoint(x: from.x + way.dx * t, y: from.y + way.dy * t))
                    return sum + missing * missing
                } / Double(steps)
            }
            return cost < most ? (at, cost) : nil
        }
        // Every few pixels with a long reach, then all those by the best.
        let apart = max(1, wide / 16)
        var nearest = (u: 0, v: 0)
        for u in stride(from: -wide, through: wide, by: apart) {
            for v in stride(from: -wide, through: wide, by: apart) {
                if let found = tried(u, v, most: best?.cost ?? Self.worstTip) { (best, nearest) = (found, (u, v)) }
            }
        }
        if apart > 1, best != nil {
            let (u, v) = nearest
            for du in -apart...apart {
                for dv in -apart...apart { if let found = tried(u + du, v + dv, most: best?.cost ?? 0) { best = found } }
            }
        }
        return best
    }

    /// The line's middle from `a` to `b`, found again near the straight way.
    private func way(from a: CGPoint, to b: CGPoint) -> [CGPoint] {
        let way = b - a, long = way.length, steps = max(2, Int(long)), wide = 4
        guard long > 0 else { return [a, b] }
        let across = CGVector(dx: -way.dy / long, dy: way.dx / long), width = 2 * wide + 1
        func at(_ k: Int, _ d: Int) -> CGPoint {
            let t = Double(k) / Double(steps)
            return CGPoint(x: a.x + way.dx * t + across.dx * Double(d), y: a.y + way.dy * t + across.dy * Double(d))
        }
        var cost = [Double](repeating: 1000, count: width), from: [[Int]] = []
        cost[wide] = 0
        for k in 1...steps {
            var next = cost, came = [Int](repeating: 0, count: width)
            for d in 0..<width {
                let least = (max(0, d - 1)...min(width - 1, d + 1)).min { cost[$0] + ($0 == d ? 0 : 0.3) < cost[$1] + ($1 == d ? 0 : 0.3) } ?? d
                let off = Double(d - wide) / Double(wide)
                next[d] = cost[least] + (least == d ? 0 : 0.3) + brightness(at(k, d - wide)) / 100 + 0.2 * off * off
                came[d] = least
            }
            cost = next
            from.append(came)
        }
        var d = wide, found: [CGPoint] = []
        for k in stride(from: steps, through: 1, by: -1) {
            found.append(at(k, d - wide))
            d = from[k - 1][d]
        }
        found.append(a)
        return found.reversed()
    }

    /// Puts the outline along both lines from `from` and `to` to `end`, as far
    /// from their middles as it is where they start.
    private func put(
        _ end: CGPoint, from: (index: Int, at: CGPoint), to: (index: Int, at: CGPoint), tip: Int, _ samples: [Sample], _ found: Edges, side: Side,
        _ places: inout [CGPoint?], _ on: inout [Bool]
    ) {
        let n = samples.count
        /// How far from the line's middle the outline is put, to the left.
        func aside(_ index: Int) -> Double {
            let near = (-5...5).compactMap { k -> Double? in
                let i = (index + k + n) % n
                guard let place = found.places[i], let middle = found.middles[i] else { return nil }
                let off = place - middle
                return Double(off.dx * samples[i].normal.dx + off.dy * samples[i].normal.dy)
            }.sorted()
            return near.isEmpty ? 0 : near[near.count / 2]
        }
        let base = CGPoint(x: (from.at.x + to.at.x) / 2, y: (from.at.y + to.at.y) / 2), out = end - base
        guard out.length > 0 else { return }
        let axis = out / out.length
        // Where the ink ends: halfway from its darkness to what is past it.
        let shades = (-8...12).map { brightness(CGPoint(x: end.x + axis.dx * Double($0) / 2, y: end.y + axis.dy * Double($0) / 2)) }
        let darkest = shades.min() ?? 0, brightest = shades.dropFirst(9).max() ?? 0
        var last = end
        if let past = shades.indices.last(where: { shades[$0] < (darkest + brightest) / 2 }), past < shades.count - 1 {
            last = CGPoint(x: end.x + axis.dx * (Double(past - 8) / 2 + 0.25), y: end.y + axis.dy * (Double(past - 8) / 2 + 0.25))
        }
        let into = way(from: from.at, to: end), back = Array(way(from: to.at, to: end).reversed())
        func moved(_ line: [CGPoint], _ off: Double) -> [CGPoint] {
            line.indices.map { i in
                let a = line[max(0, i - 3)], b = line[min(line.count - 1, i + 3)], way = b - a, long = way.length
                guard long > 0 else { return line[i] }
                return CGPoint(x: line[i].x - way.dy / long * off, y: line[i].y + way.dx / long * off)
            }
        }
        let half = max(abs(aside(from.index)), abs(aside(to.index)))
        // In the middle of a stroke they share, the sides a little apart, or
        // they would cross.
        let gap = side == .middle ? 0.4 * (Double(axis.dx * (from.at.y - base.y) - axis.dy * (from.at.x - base.x)) < 0 ? -1.0 : 1) : 0
        var one = moved(into, aside(from.index) + gap), other = moved(back, aside(to.index) + gap), point = last
        switch side {
        case .around: break
        case .middle: point = CGPoint(x: last.x - axis.dx * 1.2, y: last.y - axis.dy * 1.2)
        case .within:
            // Its sides meet short of the end, where the line's inner edges do.
            let across = CGVector(dx: -axis.dy, dy: axis.dx)
            func apart(_ a: CGPoint, _ b: CGPoint) -> Double { Double((b.x - a.x) * across.dx + (b.y - a.y) * across.dy) }
            let begun = apart(one[0], other[other.count - 1])
            while one.count > 2, other.count > 2, apart(one[one.count - 1], other[0]) * begun <= abs(begun) * 0.8 {
                one.removeLast()
                other.removeFirst()
            }
            point = CGPoint(x: (one[one.count - 1].x + other[0].x) / 2 + axis.dx * half, y: (one[one.count - 1].y + other[0].y) / 2 + axis.dy * half)
        }
        // No nearer the end than the tip is, or it would turn back.
        func short(_ p: CGPoint) -> Bool { Double((point.x - p.x) * axis.dx + (point.y - p.y) * axis.dy) > 0.75 }
        one = one.filter(short)
        other = other.filter(short)
        let line = one + [point] + other
        let count = (to.index - from.index + n) % n
        for k in 0...count {
            let at = Double(k) / Double(count) * Double(line.count - 1), i = min(Int(at), line.count - 2), t = at - Double(i)
            places[(from.index + k) % n] = CGPoint(x: line[i].x + (line[i + 1].x - line[i].x) * t, y: line[i].y + (line[i + 1].y - line[i].y) * t)
            on[(from.index + k) % n] = true
        }
        // The tip itself, which the even steps may pass by.
        places[(from.index + Int((Double(one.count) / Double(line.count - 1) * Double(count)).rounded())) % n] = point
    }

    // MARK: The path again

    /// `path` with the samples that have a place fitted through those, and its
    /// own points and curves kept between.
    private static func rebuilt(_ path: FreePath, _ samples: [Sample], _ places: [CGPoint?], on: [Bool]) -> FreePath? {
        let n = samples.count
        var on = on
        // Too short a stretch left between two on lines is a gap in them.
        func runs(_ value: Bool) -> [(start: Int, count: Int)] {
            guard let begin = (0..<n).first(where: { on[$0] == value && on[($0 + n - 1) % n] != value }) else { return [] }
            var found: [(Int, Int)] = [], i = 0
            while i < n {
                guard on[(begin + i) % n] == value else { i += 1; continue }
                let start = i
                while i < n, on[(begin + i) % n] == value { i += 1 }
                found.append(((begin + start) % n, i - start))
            }
            return found
        }
        for run in runs(false) where run.count < 10 { for k in 0..<run.count { on[(run.start + k) % n] = true } }
        for run in runs(true) where run.count < 12 { for k in 0..<run.count { on[(run.start + k) % n] = false } }
        guard on.contains(true) else { return nil }
        guard on.contains(false) else {
            let loop = OutlineFitting.evened(places.compactMap { $0 })
            return loop.count >= 24 ? OutlineFitting.fitted(loop, tolerance: tolerance) : nil
        }
        var parts: [(made: [FreePath.Vertex], start: Int, end: Int)] = []
        for run in runs(true) {
            let points = (0..<run.count).compactMap { places[(run.start + $0) % n] }
            let made = OutlineFitting.fitted(open: OutlineFitting.evened(points, closed: false), tolerance: tolerance)
            if made.count >= 2 { parts.append((made, run.start, (run.start + run.count - 1) % n)) }
        }
        guard !parts.isEmpty else { return nil }
        var vertices: [FreePath.Vertex] = []
        // Between two, as it was drawn from the end of one to the next.
        let gaps = parts.indices.map { k in drawn(path, from: samples[parts[k].end], to: samples[parts[(k + 1) % parts.count].start]) }
        for k in parts.indices {
            let before = (k + parts.count - 1) % parts.count
            parts[k].made[0].inTangent = gaps[before].arriving
            parts[k].made[parts[k].made.count - 1].outTangent = gaps[k].leaving
        }
        for k in parts.indices { vertices += parts[k].made + gaps[k].between }
        return FreePath(vertices: vertices, closed: true)
    }

    /// The path from one place on it to another further round: the points
    /// between, and the tangents its ends have. A point of its own right by
    /// an end is left out, for the end takes its place.
    private static func drawn(
        _ path: FreePath, from a: Sample, to b: Sample
    ) -> (leaving: CGVector, between: [FreePath.Vertex], arriving: CGVector) {
        if a.segment == b.segment, b.t > a.t {
            guard !path.isStraight(a.segment) else { return (.zero, [], .zero) }
            var piece = FreePath(vertices: [path.vertices[a.segment], path.vertices[path.segmentEnd(a.segment)]])
            piece.split(segment: 0, at: b.t)
            piece.split(segment: 0, at: a.t / b.t)
            return (piece.vertices[1].outTangent, [], piece.vertices[2].inTangent)
        }
        var first = FreePath(vertices: [path.vertices[a.segment], path.vertices[path.segmentEnd(a.segment)]])
        first.split(segment: 0, at: a.t)
        var last = FreePath(vertices: [path.vertices[b.segment], path.vertices[path.segmentEnd(b.segment)]])
        last.split(segment: 0, at: b.t)
        var between: [FreePath.Vertex] = [], index = path.segmentEnd(a.segment)
        while true {
            between.append(path.vertices[index])
            if index == b.segment { break }
            index = path.segmentEnd(index)
        }
        between[0].inTangent = first.vertices[2].inTangent
        between[between.count - 1].outTangent = last.vertices[0].outTangent
        var leaving = first.vertices[1].outTangent, arriving = last.vertices[1].inTangent
        while let point = between.first, TraceTool.distance(point.point, a.point) < 5 {
            leaving = point.outTangent
            between.removeFirst()
        }
        while let point = between.last, TraceTool.distance(point.point, b.point) < 5 {
            arriving = point.inTangent
            between.removeLast()
        }
        return (leaving, between, arriving)
    }

    private static let tolerance = 0.6
}
