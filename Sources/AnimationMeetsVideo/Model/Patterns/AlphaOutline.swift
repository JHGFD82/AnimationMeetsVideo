import CoreGraphics
import Foundation

/// The outline of a picture: where its alpha is a half, which puts a
/// smoothed or feathered edge in its middle.
enum AlphaOutline {
    /// `alpha` in rows of `width` from the top, every `step`th byte, as rings
    /// in the picture's pixels, y down. Holes run the other way round.
    static func rings(_ alpha: UnsafeBufferPointer<UInt8>, step: Int = 1, width: Int, height: Int, tolerance: Double = 0.15) -> [[CGPoint]] {
        guard width > 0, height > 0, alpha.count > ((height * width) - 1) * step else { return [] }
        let columns = width + 2
        @inline(__always) func value(_ x: Int, _ y: Int) -> Int {
            x < 0 || y < 0 || x >= width || y >= height ? 0 : Int(alpha[(y * width + x) * step])
        }
        // Between four samples the line goes from one side to another, what
        // is inside on its left. Each side is crossed once by a line coming
        // and one going, so they join into rings.
        var next: [Int: Int] = [:]
        for y in -1..<height {
            var left = (value(-1, y) > 127 ? 1 : 0) | (value(-1, y + 1) > 127 ? 8 : 0)
            for x in -1..<width {
                let right = (value(x + 1, y) > 127 ? 2 : 0) | (value(x + 1, y + 1) > 127 ? 4 : 0)
                let kind = left | right
                left = (right & 2 != 0 ? 1 : 0) | (right & 4 != 0 ? 8 : 0)
                guard kind != 0, kind != 15 else { continue }
                let corner = (y + 1) * columns + x + 1
                let top = 2 * corner, side = top + 1, bottom = 2 * (corner + columns), far = 2 * (corner + 1) + 1
                switch kind {
                case 1: next[side] = top
                case 2: next[top] = far
                case 3: next[side] = far
                case 4: next[far] = bottom
                case 5: (next[side], next[far]) = (top, bottom)
                case 6: next[top] = bottom
                case 7: next[side] = bottom
                case 8: next[bottom] = side
                case 9: next[bottom] = top
                case 10: (next[top], next[bottom]) = (far, side)
                case 11: next[bottom] = far
                case 12: next[far] = side
                case 13: next[far] = top
                default: next[top] = side
                }
            }
        }
        /// Where the line crosses a side: samples are at the pixels' middles.
        func point(_ edge: Int) -> CGPoint {
            let x = (edge / 2) % columns - 1, y = (edge / 2) / columns - 1
            let isUpright = edge % 2 == 1
            let a = Double(value(x, y)), b = Double(isUpright ? value(x, y + 1) : value(x + 1, y))
            let part = a == b ? 0.5 : ((127.5 - a) / (b - a)).clamped(between: 0, and: 1)
            return CGPoint(x: Double(x) + 0.5 + (isUpright ? 0 : part), y: Double(y) + 0.5 + (isUpright ? part : 0))
        }
        var rings: [[CGPoint]] = []
        for start in next.keys.sorted() {
            guard next[start] != nil else { continue }
            var ring: [CGPoint] = [], edge = start
            while let to = next.removeValue(forKey: edge) {
                ring.append(point(edge))
                edge = to
            }
            // Dust says nothing about the art's shape.
            guard abs(PatternGeometry.signedArea(ring)) > 2 else { continue }
            let plain = simplified(ring, tolerance)
            if plain.count > 2 { rings.append(plain) }
        }
        return rings
    }

    /// `ring` without the points that are no farther than `tolerance` from
    /// the line without them.
    static func simplified(_ ring: [CGPoint], _ tolerance: Double) -> [CGPoint] {
        guard ring.count > 4, let first = ring.first else { return ring }
        // In two halves, from the first point to the one farthest from it.
        let far = ring.indices.max { (ring[$0] - first).length < (ring[$1] - first).length } ?? 0
        guard far > 0 else { return ring }
        let closed = ring + [first]
        var kept = Array(repeating: false, count: closed.count)
        kept[0] = true
        kept[far] = true
        var waiting = [(0, far), (far, closed.count - 1)]
        while let (from, to) = waiting.popLast() {
            guard to > from + 1 else { continue }
            let a = closed[from], line = closed[to] - a, length = Double(line.length)
            var worst = (at: from, off: tolerance)
            for index in from + 1..<to {
                let to = closed[index] - a
                let off = length > 1e-9 ? abs(Double(line.dx * to.dy - line.dy * to.dx)) / length : Double(to.length)
                if off > worst.off { worst = (index, off) }
            }
            guard worst.at > from else { continue }
            kept[worst.at] = true
            waiting += [(from, worst.at), (worst.at, to)]
        }
        return ring.indices.filter { kept[$0] }.map { ring[$0] }
    }
}
