import CoreGraphics
import Foundation

/// The table of symmetries: each layout's cell, strides and moves, from
/// whatever origin is handiest (`PatternGeometry` moves it to the cell's
/// Center). The corners go round clockwise as seen, y down.
struct PatternTable {
    let corners: [CGPoint]
    let strides: (CGVector, CGVector)
    /// What makes a period from the first cell, itself first.
    let moves: [CGAffineTransform]

    init(_ layout: PatternLayout, _ cell: PatternCell) {
        let w = cell.width, h = cell.height, s = cell.size
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        func v(_ x: Double, _ y: Double) -> CGVector { CGVector(dx: x, dy: y) }
        let rectangle = [p(-w / 2, -h / 2), p(w / 2, -h / 2), p(w / 2, h / 2), p(-w / 2, h / 2)]
        let square = [p(-s / 2, -s / 2), p(s / 2, -s / 2), p(s / 2, s / 2), p(-s / 2, s / 2)]
        /// (±x + tx, ±y + ty).
        func flip(_ sx: Double, _ sy: Double, _ tx: Double = 0, _ ty: Double = 0) -> CGAffineTransform {
            CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: tx, ty: ty)
        }
        /// By so many twelfths of a turn about the origin.
        func turn(_ twelfths: Int) -> CGAffineTransform {
            let (c, s) = Self.unit(twelfths)
            return CGAffineTransform(a: c, b: s, c: -s, d: c, tx: 0, ty: 0)
        }
        func about(_ point: CGPoint, _ move: CGAffineTransform) -> CGAffineTransform {
            CGAffineTransform(translationX: -point.x, y: -point.y).concatenating(move)
                .concatenating(CGAffineTransform(translationX: point.x, y: point.y))
        }
        let id = CGAffineTransform.identity
        /// Over the level line through the origin.
        let over = flip(1, -1)
        let root3 = 3.0.squareRoot()

        switch layout {
        case .grid, .halfTurn:
            let foot = h * tan(cell.lean * .pi / 180)
            corners = [p(-w / 2 - foot / 2, -h / 2), p(w / 2 - foot / 2, -h / 2), p(w / 2 + foot / 2, h / 2), p(-w / 2 + foot / 2, h / 2)]
            let isRows = cell.staggerAxis == .rows
            let along = isRows ? v(w, 0) : v(w + cell.stagger * foot, cell.stagger * h)
            let below = isRows ? v(foot + cell.stagger * w, h) : v(foot, h)
            if layout == .grid {
                strides = (along, below)
                moves = [id]
            } else if isRows {
                // The row below is turned, the one below that isn't.
                strides = (along, v(below.dx + foot, 2 * h))
                moves = [id, flip(-1, -1, below.dx, below.dy)]
            } else {
                strides = (v(along.dx + w, along.dy), below)
                moves = [id, flip(-1, -1, along.dx, along.dy)]
            }
        case .hexagon, .hexagonHalfTurn:
            let top = h * cell.point
            // With no slanted part it is a rectangle, not six corners on
            // four lines.
            corners = top == 0 ? rectangle : top == h / 2
                ? [p(0, -h / 2), p(w / 2, 0), p(0, h / 2), p(-w / 2, 0)]
                : [p(0, -h / 2), p(w / 2, -h / 2 + top), p(w / 2, h / 2 - top), p(0, h / 2), p(-w / 2, h / 2 - top), p(-w / 2, -h / 2 + top)]
            strides = (v(w, 0), layout == .hexagon ? v(w / 2, h - top) : v(0, 2 * (h - top)))
            moves = layout == .hexagon ? [id] : [id, flip(-1, -1, w / 2, h - top)]
        case .mirror:
            corners = rectangle
            strides = (v(2 * w, 0), v(0, h))
            moves = [id, flip(-1, 1, w)]
        case .glide:
            corners = rectangle
            strides = (v(w, 0), v(0, 2 * h))
            moves = [id, flip(-1, 1, 0, h)]
        case .mirrorAndGlide:
            corners = rectangle
            strides = (v(w, h), v(-w, h))
            moves = [id, flip(-1, 1, w)]
        case .doubleMirror:
            corners = rectangle
            strides = (v(2 * w, 0), v(0, 2 * h))
            moves = [id, flip(-1, 1, w), flip(1, -1, 0, h), flip(-1, -1, w, h)]
        case .mirrorAndTurn:
            corners = rectangle
            strides = (v(2 * w, 0), v(0, 2 * h))
            moves = [id, flip(-1, 1, w), flip(-1, -1, 0, h), flip(1, -1, w, h)]
        case .doubleGlide:
            corners = rectangle
            strides = (v(2 * w, 0), v(0, 2 * h))
            moves = [id, flip(1, -1, w), flip(-1, 1, 0, h), flip(-1, -1, w, h)]
        case .threeMirrors:
            corners = rectangle
            strides = (v(2 * w, h), v(0, 2 * h))
            moves = [id, flip(-1, -1, w), flip(1, -1, 0, h), flip(-1, 1, -w)]
        case .pinwheel:
            corners = square
            strides = (v(2 * s, 0), v(0, 2 * s))
            moves = (0..<4).map { about(p(s / 2, s / 2), turn(3 * $0)) }
        case .quarterMirror:
            corners = square
            strides = (v(2 * s, 2 * s), v(-2 * s, 2 * s))
            let mirror = flip(-1, 1, s), turns = (0..<4).map { about(p(-s / 2, -s / 2), turn(3 * $0)) }
            moves = turns + turns.map { mirror.concatenating($0) }
        case .squareKaleidoscope:
            corners = [p(0, 0), p(s, 0), p(s, s)]
            strides = (v(2 * s, 0), v(0, 2 * s))
            let turns = (0..<4).map { turn(3 * $0) }
            moves = turns + turns.map { over.concatenating($0) }
        case .threeTurn:
            corners = (0..<6).map { index in
                let (c, d) = Self.unit(2 * index - 3)
                return p(s * c, s * d)
            }
            strides = (v(1.5 * root3 * s, 1.5 * s), v(0, 3 * s))
            moves = (0..<3).map { about(p(0, s), turn(4 * $0)) }
        case .sixTurn, .triangleMirror:
            corners = [p(0, 0), p(s, 0), p(s / 2, root3 / 2 * s)]
            strides = (v(1.5 * s, root3 / 2 * s), v(0, root3 * s))
            let turns = (0..<3).map { turn(4 * $0) }
            moves = layout == .sixTurn ? (0..<6).map { turn(2 * $0) } : turns + turns.map { over.concatenating($0) }
        case .threeTurnAndMirror:
            // The apex at the origin, the long side below it.
            let drop = s / (2 * root3)
            corners = [p(0, 0), p(s / 2, drop), p(-s / 2, drop)]
            strides = (v(s, 0), v(s / 2, root3 / 2 * s))
            let mirror = flip(1, -1, 0, 2 * drop), turns = (0..<3).map { turn(4 * $0) }
            moves = turns + turns.map { mirror.concatenating($0) }
        case .kaleidoscope:
            corners = [p(0, 0), p(s, 0), p(s, s / root3)]
            strides = (v(2 * s, 0), v(s, root3 * s))
            let turns = (0..<6).map { turn(2 * $0) }
            moves = turns + turns.map { over.concatenating($0) }
        }
    }

    /// The cosine and sine of so many twelfths of a turn, the simple ones
    /// exact.
    private static func unit(_ twelfths: Int) -> (cos: Double, sin: Double) {
        let half = 3.0.squareRoot() / 2
        let cosines = [1, half, 0.5, 0, -0.5, -half, -1, -half, -0.5, 0, 0.5, half]
        let at = ((twelfths % 12) + 12) % 12
        return (cosines[at], cosines[(at + 9) % 12])
    }
}
