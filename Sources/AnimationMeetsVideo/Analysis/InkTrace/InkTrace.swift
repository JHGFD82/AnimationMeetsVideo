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
    /// The widest line looked for, in pixels of a frame 1080 high.
    let lineWidth: Double

    /// The widest line found by default, in pixels of a frame 1080 high.
    static let defaultLineWidth = 8.0

    init(_ picture: SubjectPicture, lineWidth: Double = InkTrace.defaultLineWidth) {
        width = picture.width
        height = picture.height
        self.lineWidth = lineWidth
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
            line[i] = UInt8(min(255, Int(strength[i]) * 255 / max(Self.faintest, Int(strongest[i]) * 3 / 4)))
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

    /// The strength under which a line is no surer than noise.
    private static let faintest = 36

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
        let around = (0..<(lap + 2 * extra)).map { stations[$0 % lap] }
        guard let found = way(through: around, reach: reach) else { return nil }
        // Where it passes one station and the same one a lap later.
        let from = found.passes[extra], to = found.passes[extra + lap]
        guard to > from else { return nil }
        var points = Array(found.points[from..<to])
        if let first = points.first, let last = points.last { points += Self.straight(from: last, to: first).dropFirst().dropLast() }
        guard points.count >= 8 else { return nil }
        return Loop(points: points, onLine: share(of: points))
    }

    /// The way a drag goes that hasn't closed: nil for a drag of a point.
    func path(along drag: [CGPoint], reach: Double) -> [SIMD2<Int32>]? {
        let stations = Self.stations(along: drag, every: max(3, reach * 0.7)).map(held)
        guard stations.count >= 2 else { return nil }
        return way(through: stations, reach: reach)?.points
    }

    /// The share of `points` on a line.
    func share(of points: [SIMD2<Int32>]) -> Double {
        guard !points.isEmpty else { return 0 }
        return Double(points.reduce(0) { $0 + (line[Int($1.y) * width + Int($1.x)] >= 110 ? 1 : 0) }) / Double(points.count)
    }

    /// The cheapest way that passes within `reach` of each of `stations`
    /// in turn, and where in it each is passed. Worked out a station at a
    /// time: from what it costs to be at each pixel round one, what it
    /// costs to be at each pixel round the next.
    private func way(through stations: [CGPoint], reach: Double) -> (points: [SIMD2<Int32>], passes: [Int])? {
        struct Layer {
            var x0: Int, y0: Int, w: Int
            /// Where each pixel was come to from, as an index in the
            /// layer; itself where the layer was entered.
            var from: [Int32]
        }
        let r = max(1, reach)
        var layers: [Layer] = []
        layers.reserveCapacity(stations.count)
        /// The cost of being at each pixel round the station reached.
        var start: [(x: Int, y: Int, cost: Float)] = []
        func disc(_ center: CGPoint) -> [(x: Int, y: Int)] {
            var found: [(Int, Int)] = []
            let cx = Double(center.x), cy = Double(center.y)
            for y in max(0, Int(cy - r))...max(max(0, Int(cy - r)), min(height - 1, Int(cy + r))) {
                for x in max(0, Int(cx - r))...max(max(0, Int(cx - r)), min(width - 1, Int(cx + r))) {
                    let dx = Double(x) - cx, dy = Double(y) - cy
                    if dx * dx + dy * dy <= r * r { found.append((x, y)) }
                }
            }
            return found
        }
        start = disc(stations[0]).map { ($0.x, $0.y, Self.costs[Int(line[$0.y * width + $0.x])]) }
        var heap = CostHeap()
        for (a, b) in zip(stations, stations.dropFirst()) {
            // The corridor between the two, reach either side.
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
            for (x, y, c) in start {
                let i = (y - y0) * w + x - x0
                cost[i] = c - least
                from[i] = Int32(i)
                heap.push(c - least, Int32(i))
            }
            let goal = disc(b)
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
            layers.append(Layer(x0: x0, y0: y0, w: w, from: from))
            start = goal.compactMap { x, y in
                let c = cost[(y - y0) * w + x - x0]
                return c.isFinite ? (x, y, c) : nil
            }
            guard !start.isEmpty else { return nil }
        }
        // Back from the cheapest end.
        guard let end = start.min(by: { $0.cost < $1.cost }) else { return nil }
        var points = [SIMD2(Int32(end.x), Int32(end.y))]
        var passes = [0]
        for layer in layers.reversed() {
            var i = (Int(points.last!.y) - layer.y0) * layer.w + Int(points.last!.x) - layer.x0
            while layer.from[i] >= 0, Int(layer.from[i]) != i {
                i = Int(layer.from[i])
                points.append(SIMD2(Int32(i % layer.w + layer.x0), Int32(i / layer.w + layer.y0)))
            }
            passes.append(points.count - 1)
        }
        let last = points.count - 1
        return (points.reversed(), passes.reversed().map { last - $0 })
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
