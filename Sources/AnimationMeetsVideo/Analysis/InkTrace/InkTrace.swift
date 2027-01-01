import CoreGraphics
import Foundation

/// Follows a drawing's outline from a rough drag along it (see
/// docs/mask-designer.md, "Following a line"): the cheapest way through
/// the picture that keeps within reach of the drag, where going along a
/// line costs little and leaving it a lot.
///
/// The way passes somewhere within reach of each point of the drag in
/// turn, wherever is cheapest for the whole, rather than snapping each to
/// the line nearest it: one caught by a fold inside the object would send
/// it the wrong way.
struct InkTrace: Sendable {
    /// Which side of the line the selection ends on.
    enum Edge: String, CaseIterable, Identifiable, Sendable {
        /// The outline goes with the object.
        case withLine
        case middle
        case withoutLine

        var id: Self { self }

        var name: String {
            switch self {
            case .withLine: "With Line"
            case .middle: "Middle"
            case .withoutLine: "Without Line"
            }
        }
    }

    /// A loop found, in the picture's pixels.
    struct Loop: Equatable, Sendable {
        /// The pixels it goes through, in order, the last beside the first.
        var points: [SIMD2<Int32>]
        /// The share of it that lies on a line, 0...1.
        var onLine: Double
    }

    let width: Int
    let height: Int
    /// How much of a line each pixel is, 0...255, against the strongest
    /// round it, so faint lines of a night scene count as black ones do.
    let line: [UInt8]
    /// How much darker than both sides of it each pixel is
    /// (`InkSnap.Lines.ink`, with lines as wide as asked).
    let ink: [UInt8]
    /// What counts as a line, as the person set it.
    let tuning: Tuning

    struct Tuning: Equatable, Sendable {
        /// The widest line looked for, in pixels of a frame 1080 high.
        var lineWidth = InkTrace.defaultLineWidth
        /// How faint a line may be and still count, 0...1.
        var sensitivity = InkTrace.defaultSensitivity

        /// The strength under which a line is no surer than noise: 36 in
        /// the middle, 10 at the most sensitive (a step of 20 between two
        /// dark colors) and 130 at the least (black ink alone).
        var faintest: Int { Int((36 * pow(3.6, 1 - 2 * min(1, max(0, sensitivity)))).rounded()) }
    }

    private var lineWidth: Double { tuning.lineWidth }

    /// The widest line found by default, in pixels of a frame 1080 high.
    static let defaultLineWidth = 8.0
    static let defaultSensitivity = 0.5

    init(_ picture: SubjectPicture, lineWidth: Double = InkTrace.defaultLineWidth) {
        self.init(picture, tuning: Tuning(lineWidth: lineWidth))
    }

    init(_ picture: SubjectPicture, tuning: Tuning) {
        width = picture.width
        height = picture.height
        self.tuning = tuning
        let lineWidth = tuning.lineWidth, faintest = tuning.faintest
        let width = width, height = height, count = width * height
        func filtered(_ plane: [UInt8], _ reach: Int, highest: Bool) -> [UInt8] {
            highest ? PlaneFilter.highest(plane, width: width, height: height, reach: reach)
                : PlaneFilter.lowest(plane, width: width, height: height, reach: reach)
        }
        var luma = [UInt8](repeating: 0, count: count)
        var steps = [UInt8](repeating: 0, count: count)
        // A change of color with none in brightness is an edge too, so each
        // channel's steps count.
        for channel in 0..<3 {
            var plane = [UInt8](repeating: 0, count: count)
            picture.pixels.withUnsafeBufferPointer { pixels in
                for i in 0..<count { plane[i] = pixels[i * 4 + channel] }
            }
            let high = filtered(plane, 1, highest: true), low = filtered(plane, 1, highest: false)
            for i in 0..<count { steps[i] = max(steps[i], high[i] - low[i]) }
        }
        picture.pixels.withUnsafeBufferPointer { pixels in
            for i in 0..<count {
                luma[i] = UInt8((Int(pixels[i * 4 + 2]) * 54 + Int(pixels[i * 4 + 1]) * 183 + Int(pixels[i * 4]) * 19) >> 8)
            }
        }
        // A line narrower than twice the reach is closed over by the paper
        // either side of it.
        let reach = max(1, Int((lineWidth * Double(height) / 1080 / 2).rounded(.up)))
        let closed = filtered(filtered(luma, reach, highest: true), reach, highest: false)
        var ink = [UInt8](repeating: 0, count: count)
        var strength = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            ink[i] = closed[i] > luma[i] ? closed[i] - luma[i] : 0
            strength[i] = UInt8(min(255, 2 * Int(ink[i]) + Int(steps[i]) / 2))
        }
        let strongest = filtered(strength, picture.scaled(10), highest: true)
        var line = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            line[i] = UInt8(min(255, Int(strength[i]) * 255 / max(faintest, Int(strongest[i]) * 3 / 4)))
        }
        // The frame's edge ends whatever runs past it, so it is as good as
        // a line.
        for x in 0..<width {
            line[x] = 255
            line[(height - 1) * width + x] = 255
        }
        for y in 0..<height {
            line[y * width] = 255
            line[y * width + width - 1] = 255
        }
        self.ink = ink
        self.line = line
    }

    /// What a step onto a pixel costs, by how much of a line it is, in
    /// units of going along a sure one.
    private static let costs: [Float] = (0...255).map { value in
        let off = 1 - Float(value) / 255
        return 1 + 14 * off * off
    }

    // MARK: Following a drag

    /// The loop a drag closes: `drag` in the picture's pixels, as far as
    /// `reach` from the line. Nil for a drag too short to go round
    /// anything.
    func loop(along drag: [CGPoint], reach: Double) -> Loop? {
        var stations = Self.stations(along: drag + [drag.first].compactMap { $0 }, every: max(3, reach * 0.7)).map(held)
        if stations.count > 1 { stations.removeLast() }
        guard stations.count >= 3 else { return nil }
        // Round again, so where it began is as settled by what comes
        // before as by what comes after; the lap is taken from the middle.
        let lap = stations.count, extra = min(lap, 12)
        let guided = guided(stations, reach: reach)
        let around = (0..<(lap + 2 * extra)).map { guided[$0 % lap] }
        guard let found = way(through: around, reach: reach) else { return nil }
        // Where it passes one station and the same one a lap later.
        let from = found.passes[extra], to = found.passes[extra + lap]
        guard to > from else { return nil }
        var points = Array(found.points[from..<to])
        if let first = points.first, let last = points.last { points += Self.straight(from: last, to: first).dropFirst().dropLast() }
        guard points.count >= 8 else { return nil }
        return Loop(points: points, onLine: share(of: points))
    }

    /// Stations along an outline given, round and closed: where it turns
    /// sharply (a lock's tip, a corner) the way must pass the line nearest,
    /// as through a point clicked, so a hairpin the outline has is kept;
    /// elsewhere the reach narrows near other lines and turns as the
    /// brush's does, about the line nearest.
    private func guided(_ points: [CGPoint], reach: Double) -> [Station] {
        let n = points.count
        // Over two stations each way: a turn rounded off over a few.
        let arm = n >= 12 ? 2 : 1
        func turn(at i: Int) -> Double {
            let a = points[i], before = points[(i + n - arm) % n], after = points[(i + arm) % n]
            let u = CGVector(dx: a.x - before.x, dy: a.y - before.y), v = CGVector(dx: after.x - a.x, dy: after.y - a.y)
            return abs(atan2(Double(u.dx * v.dy - u.dy * v.dx), Double(u.dx * v.dx + u.dy * v.dy)))
        }
        let turns = (0..<n).map(turn)
        return (0..<n).map { i in
            let point = points[i]
            // The sharpest of a turn of more than 100°.
            let sharpest = (1...arm).allSatisfy { turns[i] >= turns[(i + n - $0) % n] && turns[i] > turns[(i + $0) % n] }
            if n >= 6, turns[i] > 100 * .pi / 180, sharpest {
                return Station(point: fixed(near: point, reach: reach * 1.25), radius: Self.fixedRadius)
            }
            let before = points[(i + n - 1) % n], after = points[(i + 1) % n]
            let narrowed = narrowed(at: point, heading: CGVector(dx: after.x - before.x, dy: after.y - before.y), most: reach)
            return Station(point: narrowed.radius < reach ? narrowed.on : point, radius: narrowed.radius)
        }
    }

    /// The way a drag goes that hasn't closed, ending as near its end as
    /// the line lets it: nil for a drag of a point.
    func path(along drag: [CGPoint], reach: Double) -> [SIMD2<Int32>]? {
        var following = Following(reach: reach)
        return path(along: drag, continuing: &following)
    }

    /// `path(along:reach:)` for a drag that grows: what `following` has
    /// worked out for the stations the drag still passes is kept, and only
    /// the rest is worked out, so a long drag is followed as fast as a
    /// short one.
    func path(along drag: [CGPoint], continuing following: inout Following) -> [SIMD2<Int32>]? {
        let stations = stations(along: drag, reach: following.reach, fixedStart: false, known: &following.radii)
        guard stations.count >= 2, follow(&following, through: stations), let end = stations.last else { return nil }
        return way(of: following, toward: end.point)?.points
    }

    /// What counts as a line, white, on nothing: for the viewer to show.
    func linesImage() -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) where line[i] >= Self.sure {
            for channel in 0..<4 { pixels[i * 4 + channel] = 255 }
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// How much of a line a pixel is to be counted on one.
    static let sure: UInt8 = 110

    /// The share of `points` on a line.
    func share(of points: [SIMD2<Int32>]) -> Double {
        guard !points.isEmpty else { return 0 }
        return Double(points.reduce(0) { $0 + (line[Int($1.y) * width + Int($1.x)] >= Self.sure ? 1 : 0) }) / Double(points.count)
    }

    /// A place the way passes within `radius` of.
    fileprivate struct Station: Equatable, Sendable {
        var point: CGPoint
        var radius: Double
    }

    /// How near a point fixed by a click the way passes: through its pixel.
    private static let fixedRadius = 0.5

    /// The stations of a drag, or of the pointer's way from a fixed point:
    /// the first then passed through, not anywhere within reach.
    /// With `fixedStart`, each of the others within the reach the brush
    /// has there (`reach(at:heading:most:)`), as clicks are followed.
    /// `known` keeps the reach worked out at each station, for the next
    /// time the pointer has moved.
    private func stations(along drag: [CGPoint], reach: Double, fixedStart: Bool, known: inout [SIMD4<Double>: Double]) -> [Station] {
        guard let first = drag.first else { return [] }
        let points = Self.stations(along: drag, every: max(3, reach * 0.7)).map(held)
        var found = points.indices.map { k in
            guard fixedStart, k > 0 else { return Station(point: points[k], radius: reach) }
            let heading = CGVector(dx: points[k].x - points[k - 1].x, dy: points[k].y - points[k - 1].y)
            let key = SIMD4(Double(points[k].x), Double(points[k].y), Double(heading.dx), Double(heading.dy))
            let radius = known[key] ?? self.reach(at: points[k], heading: heading, most: reach)
            known[key] = radius
            return Station(point: points[k], radius: radius)
        }
        if fixedStart {
            found[0] = Station(point: held(first), radius: Self.fixedRadius)
            taper(&found, to: found[0].point)
        }
        return found
    }

    /// Near a point fixed off any line the way keeps closer to the
    /// pointer's own, the nearer the point the closer: it goes over to the
    /// point, rather than along a line beside it, out to the point and back.
    private func taper(_ stations: inout [Station], to point: CGPoint) {
        guard !isOnLine(point) else { return }
        for k in stations.indices {
            let away = hypot(Double(stations[k].point.x - point.x), Double(stations[k].point.y - point.y))
            stations[k].radius = min(stations[k].radius, max(Self.fixedRadius, away * 0.6))
        }
    }

    func isOnLine(_ point: CGPoint) -> Bool {
        let x = Int(point.x), y = Int(point.y)
        return x >= 0 && y >= 0 && x < width && y < height && line[y * width + x] >= Self.sure
    }

    /// The smallest the brush is made.
    static let leastReach = 6.0

    /// The reach the brush has at `point`, the pointer going on `heading`:
    /// `most`, but less where ink not joined to the line nearest it comes
    /// nearer, as a fold or a strand beside it, or that line turns more
    /// than 60° ahead, as at a corner or a tip; then a little short of
    /// there, and no less than `leastReach`. The pointer must be nearer the
    /// line there, and the line can't be lost to the other.
    func reach(at point: CGPoint, heading: CGVector?, most: Double) -> Double {
        narrowed(at: point, heading: heading, most: most).radius
    }

    /// `reach(at:heading:most:)`, with the place on the line nearest
    /// `point` it was worked out about.
    private func narrowed(at point: CGPoint, heading: CGVector?, most: Double) -> (radius: Double, on: CGPoint) {
        let r = max(Self.leastReach, most)
        let on = fixed(near: point, reach: r)
        let ex = Int(on.x), ey = Int(on.y)
        guard ex >= 0, ey >= 0, ex < width, ey < height, line[ey * width + ex] >= 110 else { return (r, on) }
        let x0 = max(0, ex - Int(r)), x1 = min(width - 1, ex + Int(r)), y0 = max(0, ey - Int(r)), y1 = min(height - 1, ey + Int(r))
        let w = x1 - x0 + 1, h = y1 - y0 + 1
        func isInk(_ x: Int, _ y: Int, _ least: UInt8) -> Bool { line[y * width + x] >= least }
        // The line under the pointer: the ink joined to it, within reach.
        var joined = [Bool](repeating: false, count: w * h)
        var front = [(ey - y0) * w + ex - x0]
        joined[front[0]] = true
        while let i = front.popLast() {
            let x = i % w + x0, y = i / w + y0
            for ny in max(y0, y - 1)...min(y1, y + 1) {
                for nx in max(x0, x - 1)...min(x1, x + 1) {
                    let j = (ny - y0) * w + nx - x0
                    let dx = Double(nx - ex), dy = Double(ny - ey)
                    guard !joined[j], dx * dx + dy * dy <= r * r, isInk(nx, ny, 80) else { continue }
                    joined[j] = true
                    front.append(j)
                }
            }
        }
        let length = heading.map { hypot(Double($0.dx), Double($0.dy)) } ?? 0
        let ux = length > 0 ? Double(heading!.dx) / length : 0, uy = length > 0 ? Double(heading!.dy) / length : 0
        // Its own width, edges and all, is no turn: one goes further aside.
        let own = max(5, lineWidth * Double(height) / 1080 + 2)
        var nearest = r
        for y in y0...y1 {
            for x in x0...x1 {
                let dx = Double(x - ex), dy = Double(y - ey), d = (dx * dx + dy * dy).squareRoot()
                guard d <= r, d < nearest else { continue }
                if !joined[(y - y0) * w + x - x0] {
                    if isInk(x, y, 110) { nearest = d }
                } else if length > 0 {
                    let forward = dx * ux + dy * uy, aside = abs(dx * uy - dy * ux)
                    if forward > 0, forward < d * 0.5, aside > own { nearest = d }
                }
            }
        }
        guard nearest < r else { return (r, on) }
        return (min(r, max(Self.leastReach, nearest * 0.8)), on)
    }

    // MARK: Clicking

    /// Where a click at `point` fixes the way: on the line nearest it
    /// within `reach`, its middle where it is wide; where there is none,
    /// the place clicked, in the picture. Past the frame, that is on its
    /// edge.
    func fixed(near point: CGPoint, reach: Double) -> CGPoint {
        let at = held(point), r = max(1, reach), cx = Double(at.x), cy = Double(at.y)
        var best: (point: CGPoint, score: Double)?
        for y in max(0, Int(cy - r))...max(0, min(height - 1, Int(cy + r))) {
            for x in max(0, Int(cx - r))...max(0, min(width - 1, Int(cx + r))) where line[y * width + x] >= 110 {
                let dx = Double(x) - cx, dy = Double(y) - cy, d = (dx * dx + dy * dy).squareRoot()
                guard d <= r else { continue }
                // Nearest first; of the nearest, the most a line.
                let score = d - Double(line[y * width + x]) / 255
                if score < (best?.score ?? .infinity) { best = (CGPoint(x: x, y: y), score) }
            }
        }
        return best?.point ?? CGPoint(x: Int(at.x), y: Int(at.y))
    }

    /// The way between two points clicks fixed, `from` and `to`, along the
    /// line the pointer went by (`moved`, brushed over as `brushed` says),
    /// through both of them.
    func way(from: CGPoint, by moved: [CGPoint], to: CGPoint, reach: Double) -> [SIMD2<Int32>]? {
        var known: [SIMD4<Double>: Double] = [:]
        var stations = stations(along: brushed([from] + moved, reach: reach) + [to], reach: reach, fixedStart: true, known: &known)
        if stations.count < 2 { stations.append(Station(point: held(to), radius: Self.fixedRadius)) }
        stations[stations.count - 1] = Station(point: held(to), radius: Self.fixedRadius)
        taper(&stations, to: held(to))
        var following = Following(reach: reach)
        guard follow(&following, through: stations) else { return nil }
        return way(of: following, toward: held(to))?.points
    }

    /// The line from `from`, a point a click fixed, by the way the pointer
    /// went (`moved`) to as near where it is now as the line goes, for
    /// the pointer moving on: what `following` worked out for it before is
    /// gone on from.
    func way(from: CGPoint, by moved: [CGPoint], continuing following: inout Following) -> [SIMD2<Int32>]? {
        let stations = stations(along: brushed([from] + moved, reach: following.reach), reach: following.reach, fixedStart: true, known: &following.radii)
        guard stations.count >= 2, follow(&following, through: stations), let end = stations.last else { return nil }
        return way(of: following, toward: end.point)?.points
    }

    /// The loop that `ways`, one after the other, go round, with a straight
    /// line from the end of the last back to the start of the first where
    /// they don't meet: nil for one too small to go round anything.
    func loop(joining ways: [[SIMD2<Int32>]]) -> Loop? {
        var points: [SIMD2<Int32>] = []
        for way in ways {
            guard let first = way.first else { continue }
            if let last = points.last {
                points += Self.straight(from: last, to: first).dropFirst()
                points += way.dropFirst()
            } else {
                points = way
            }
        }
        if let first = points.first, let last = points.last { points += Self.straight(from: last, to: first).dropFirst().dropLast() }
        guard points.count >= 8 else { return nil }
        return Loop(points: points, onLine: share(of: points))
    }

    /// The cost of being at a pixel round a station.
    fileprivate struct Reached: Sendable {
        var x: Int32, y: Int32
        var cost: Float
    }

    /// The way from one station to the next.
    fileprivate struct Layer: Sendable {
        var x0: Int, y0: Int, w: Int
        /// Where each pixel was come to from, as an index in the layer;
        /// itself where the layer was entered.
        var from: [Int32]
    }

    /// The cheapest ways through a drag's stations so far, kept to go on
    /// from as it grows.
    struct Following: Sendable {
        let reach: Double
        fileprivate private(set) var stations: [Station] = []
        /// `layers[k]` goes from `stations[k]` to `stations[k + 1]`.
        fileprivate var layers: [Layer] = []
        /// What it costs to be at each pixel round `stations[k]`.
        fileprivate var reached: [[Reached]] = []
        /// The brush's reach at stations met so far, by place and heading.
        fileprivate var radii: [SIMD4<Double>: Double] = [:]

        init(reach: Double) { self.reach = reach }

        /// Keeps the first `count` stations.
        fileprivate mutating func keep(_ count: Int) {
            guard count < stations.count else { return }
            stations.removeSubrange(count...)
            reached.removeSubrange(count...)
            layers.removeSubrange(max(0, count - 1)...)
        }

        fileprivate mutating func add(_ station: Station, _ costs: [Reached], by layer: Layer?) {
            stations.append(station)
            reached.append(costs)
            if let layer { layers.append(layer) }
        }
    }

    /// The cheapest way that passes within `reach` of each of `stations`
    /// in turn, and where in it each is passed.
    private func way(through stations: [Station], reach: Double) -> (points: [SIMD2<Int32>], passes: [Int])? {
        var following = Following(reach: reach)
        guard follow(&following, through: stations) else { return nil }
        return way(of: following, toward: nil)
    }

    /// Brings `following` to `stations`: what it has for the stations they
    /// begin with is kept, and from there it is worked out a station at a
    /// time, from what it costs to be at each pixel round one, what it
    /// costs to be at each pixel round the next. False when a station
    /// can't be reached.
    private func follow(_ following: inout Following, through stations: [Station]) -> Bool {
        let same = zip(following.stations, stations).prefix { $0 == $1 }.count
        following.keep(same)
        guard !stations.isEmpty else { return false }
        func disc(_ station: Station) -> [(x: Int, y: Int)] {
            var found: [(Int, Int)] = []
            let cx = Double(station.point.x), cy = Double(station.point.y), r = max(0.5, station.radius)
            for y in max(0, Int(cy - r))...max(max(0, Int(cy - r)), min(height - 1, Int(cy + r))) {
                for x in max(0, Int(cx - r))...max(max(0, Int(cx - r)), min(width - 1, Int(cx + r))) {
                    let dx = Double(x) - cx, dy = Double(y) - cy
                    if dx * dx + dy * dy <= r * r { found.append((x, y)) }
                }
            }
            return found
        }
        if following.stations.isEmpty {
            let first = disc(stations[0]).map { Reached(x: Int32($0.x), y: Int32($0.y), cost: Self.costs[Int(line[$0.y * width + $0.x])]) }
            following.add(stations[0], first, by: nil)
        }
        var heap = CostHeap()
        for station in stations[following.stations.count...] {
            let before = following.stations[following.stations.count - 1]
            let a = before.point, b = station.point, start = following.reached[following.reached.count - 1]
            // The corridor between the two, as wide as either reaches.
            let r = max(1, before.radius, station.radius)
            let x0 = max(0, Int(min(a.x, b.x) - r) - 1), x1 = min(width - 1, Int(max(a.x, b.x) + r) + 1)
            let y0 = max(0, Int(min(a.y, b.y) - r) - 1), y1 = min(height - 1, Int(max(a.y, b.y) + r) + 1)
            let w = x1 - x0 + 1, h = y1 - y0 + 1
            var cost = [Float](repeating: .infinity, count: w * h)
            var from = [Int32](repeating: -1, count: w * h)
            let ax = Double(a.x), ay = Double(a.y), ux = Double(b.x) - ax, uy = Double(b.y) - ay
            let length = max(ux * ux + uy * uy, 1e-9)
            // What a pixel costs: its line, and a little for being far
            // from the drag, so of two lines alike the nearer is taken.
            var each = [Float](repeating: -1, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    let px = Double(x + x0) - ax, py = Double(y + y0) - ay
                    let t = min(1, max(0, (px * ux + py * uy) / length))
                    let dx = px - t * ux, dy = py - t * uy, d = (dx * dx + dy * dy) / (r * r)
                    if d <= 1 { each[y * w + x] = Self.costs[Int(line[(y + y0) * width + x + x0])] + Float(1.2 * d) }
                }
            }
            heap.removeAll()
            let least = start.lazy.map(\.cost).min() ?? 0
            for reached in start {
                let i = (Int(reached.y) - y0) * w + Int(reached.x) - x0
                cost[i] = reached.cost - least
                from[i] = Int32(i)
                heap.push(reached.cost - least, Int32(i))
            }
            let goal = disc(station)
            var isGoal = [Bool](repeating: false, count: w * h)
            for (x, y) in goal { isGoal[(y - y0) * w + x - x0] = true }
            var left = goal.count
            while left > 0, let (c, at) = heap.pop() {
                let i = Int(at)
                guard c <= cost[i] else { continue }
                if isGoal[i] { left -= 1 }
                let x = i % w, y = i / w
                for ny in max(0, y - 1)...min(h - 1, y + 1) {
                    for nx in max(0, x - 1)...min(w - 1, x + 1) {
                        let n = ny * w + nx
                        guard n != i, each[n] >= 0 else { continue }
                        let next = c + each[n] * (nx != x && ny != y ? 1.41421 : 1)
                        if next < cost[n] {
                            cost[n] = next
                            from[n] = at
                            heap.push(next, Int32(n))
                        }
                    }
                }
            }
            let next = goal.compactMap { x, y -> Reached? in
                let c = cost[(y - y0) * w + x - x0]
                return c.isFinite ? Reached(x: Int32(x), y: Int32(y), cost: c) : nil
            }
            guard !next.isEmpty else { return false }
            following.add(station, next, by: Layer(x0: x0, y0: y0, w: w, from: from))
        }
        return true
    }

    /// What a pixel's distance from where a way is to end costs, beside
    /// what reaching it does: more than going along a line, less than
    /// leaving one, so the way runs on along its line as near to the end
    /// as it comes and stops there.
    private static let endPull: Float = 4

    /// The way `following` has found, and where in it each station is
    /// passed: back from the cheapest end, or with `end`, from the one as
    /// near it as the line goes.
    private func way(of following: Following, toward end: CGPoint?) -> (points: [SIMD2<Int32>], passes: [Int])? {
        guard let last = following.reached.last else { return nil }
        func price(_ reached: Reached) -> Float {
            guard let end else { return reached.cost }
            return reached.cost + Self.endPull * Float(hypot(Double(reached.x) - Double(end.x), Double(reached.y) - Double(end.y)))
        }
        guard let chosen = last.min(by: { price($0) < price($1) }) else { return nil }
        var points = [SIMD2(chosen.x, chosen.y)]
        var passes = [0]
        for layer in following.layers.reversed() {
            var i = (Int(points.last!.y) - layer.y0) * layer.w + Int(points.last!.x) - layer.x0
            while layer.from[i] >= 0, Int(layer.from[i]) != i {
                i = Int(layer.from[i])
                points.append(SIMD2(Int32(i % layer.w + layer.x0), Int32(i / layer.w + layer.y0)))
            }
            passes.append(points.count - 1)
        }
        let count = points.count - 1
        return (points.reversed(), passes.reversed().map { count - $0 })
    }

    // MARK: Finishing a loop

    /// The way on from the end of `path` to its start, for a drag let go
    /// partway: the cheapest along lines over the whole picture, keeping
    /// off what was already traced. Nil when lines lead nowhere near.
    func finish(_ path: [SIMD2<Int32>]) -> [SIMD2<Int32>]? {
        guard path.count >= 8, let first = path.first, let last = path.last else { return nil }
        // Half the size each way, which is enough to choose the lines; the
        // way found is then followed at full size.
        let w = (width + 1) / 2, h = (height + 1) / 2
        var each = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let x2 = min(width - 1, 2 * x + 1), y2 = min(height - 1, 2 * y + 1)
                let best = max(line[2 * y * width + 2 * x], line[2 * y * width + x2], line[y2 * width + 2 * x], line[y2 * width + x2])
                each[y * w + x] = Self.costs[Int(best)]
            }
        }
        let own = 5, spare = 12
        for (index, point) in path.enumerated() where index > spare && index < path.count - spare {
            let px = Int(point.x) / 2, py = Int(point.y) / 2
            for y in max(0, py - own)...min(h - 1, py + own) {
                for x in max(0, px - own)...min(w - 1, px + own) { each[y * w + x] = max(each[y * w + x], 60) }
            }
        }
        let goal = Int(first.y) / 2 * w + Int(first.x) / 2, begin = Int(last.y) / 2 * w + Int(last.x) / 2
        var cost = [Float](repeating: .infinity, count: w * h)
        var from = [Int32](repeating: -1, count: w * h)
        var heap = CostHeap()
        cost[begin] = 0
        heap.push(0, Int32(begin))
        while let (c, at) = heap.pop() {
            let i = Int(at)
            if i == goal { break }
            guard c <= cost[i] else { continue }
            let x = i % w, y = i / w
            for ny in max(0, y - 1)...min(h - 1, y + 1) {
                for nx in max(0, x - 1)...min(w - 1, x + 1) {
                    let n = ny * w + nx
                    guard n != i else { continue }
                    let next = c + each[n] * (nx != x && ny != y ? 1.41421 : 1)
                    if next < cost[n] {
                        cost[n] = next
                        from[n] = at
                        heap.push(next, Int32(n))
                    }
                }
            }
        }
        guard cost[goal].isFinite else { return nil }
        var back = [goal]
        while let at = back.last, from[at] >= 0 { back.append(Int(from[at])) }
        let rough = back.reversed().map { CGPoint(x: Double($0 % w) * 2 + 0.5, y: Double($0 / w) * 2 + 0.5) }
        return self.path(along: rough, reach: 4) ?? nil
    }

    // MARK: Brushing over

    /// `drag`, in the picture's pixels, with what it brushed over again
    /// redrawn (`retraced`), within half of `reach`. A turn to keep, as
    /// round the tip of a lock of hair, is kept by a click there.
    func brushed(_ drag: [CGPoint], reach: Double) -> [CGPoint] {
        Self.retraced(drag, near: reach / 2)
    }

    /// `drag` with what it went back over let go, so brushing over a
    /// stretch again redraws it rather than adding a loop there: a point
    /// that comes back within `near` of where the drag already went,
    /// against the way it went there, takes the drag back to that place.
    /// Only the last `near * 12` of it is looked back over, and none of its
    /// first `near * 2`, so a loop closing over its start keeps all of it.
    static func retraced(_ drag: [CGPoint], near: Double) -> [CGPoint] {
        guard near > 0 else { return drag }
        let window = near * 12, head = near * 2
        var kept: [CGPoint] = [], along: [Double] = []
        var previous: CGPoint?
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }
        for point in drag {
            defer { previous = point }
            guard let tip = kept.last, let at = along.last else {
                kept.append(point)
                along.append(0)
                continue
            }
            if let previous, kept.count >= 2 {
                let moved = CGVector(dx: point.x - previous.x, dy: point.y - previous.y)
                var best: (index: Int, distance: Double)?
                var i = kept.count - 2
                while i >= 0, at - along[i] <= window {
                    let gone = CGVector(dx: kept[i + 1].x - kept[i].x, dy: kept[i + 1].y - kept[i].y)
                    if at - along[i] > near, along[i] > head, moved.dx * gone.dx + moved.dy * gone.dy < 0 {
                        let d = distance(point, kept[i])
                        if d < near, d < (best?.distance ?? .infinity) { best = (i, d) }
                    }
                    i -= 1
                }
                if let best {
                    kept.removeSubrange((best.index + 1)...)
                    along.removeSubrange((best.index + 1)...)
                }
            }
            let last = kept.last ?? tip
            guard distance(last, point) > 0 else { continue }
            along.append((along.last ?? 0) + distance(last, point))
            kept.append(point)
        }
        return kept
    }

    // MARK: Helpers

    /// `drag` as points `every` pixels apart along it.
    static func stations(along drag: [CGPoint], every: Double) -> [CGPoint] {
        guard var last = drag.first else { return [] }
        var found = [last], along = 0.0
        for point in drag.dropFirst() {
            var left = hypot(Double(point.x - last.x), Double(point.y - last.y))
            while along + left >= every, left > 0 {
                let t = (every - along) / left
                last = CGPoint(x: last.x + (point.x - last.x) * t, y: last.y + (point.y - last.y) * t)
                found.append(last)
                left = hypot(Double(point.x - last.x), Double(point.y - last.y))
                along = 0
            }
            along += left
            last = point
        }
        if along > every / 4, let end = drag.last { found.append(end) }
        return found
    }

    /// A point of a drag kept in the picture, so one past the frame's edge
    /// goes along it.
    private func held(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), Double(width - 1)), y: min(max(point.y, 0), Double(height - 1)))
    }

    /// `points` as the pixels they are in, those outside at its edge.
    func pixels(_ points: [CGPoint]) -> [SIMD2<Int32>] {
        points.map { held($0) }.map { SIMD2(Int32($0.x), Int32($0.y)) }
    }

    static func straight(from a: SIMD2<Int32>, to b: SIMD2<Int32>) -> [SIMD2<Int32>] {
        let n = Int(max(abs(b.x - a.x), abs(b.y - a.y)))
        guard n > 0 else { return [a] }
        return (0...n).map { i in
            let t = Double(i) / Double(n)
            return SIMD2(Int32((Double(a.x) + Double(b.x - a.x) * t).rounded()), Int32((Double(a.y) + Double(b.y - a.y) * t).rounded()))
        }
    }
}

/// A heap of pixels by cost, cheapest first. Costs already beaten are left
/// in it for whoever pops them to pass over.
private struct CostHeap {
    private var items: [(cost: Float, at: Int32)] = []

    mutating func removeAll() { items.removeAll(keepingCapacity: true) }

    mutating func push(_ cost: Float, _ at: Int32) {
        items.append((cost, at))
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            guard items[i].cost < items[parent].cost else { break }
            items.swapAt(i, parent)
            i = parent
        }
    }

    mutating func pop() -> (Float, Int32)? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        guard !items.isEmpty else { return (top.cost, top.at) }
        items[0] = last
        var i = 0
        while true {
            var least = i
            for child in [2 * i + 1, 2 * i + 2] where child < items.count && items[child].cost < items[least].cost { least = child }
            guard least != i else { break }
            items.swapAt(i, least)
            i = least
        }
        return (top.cost, top.at)
    }
}
