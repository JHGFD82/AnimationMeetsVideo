import CoreGraphics
import Foundation

/// What a move of the plane that keeps every length is, from the numbers
/// of the move alone.
enum PlaneSymmetry: Equatable, Sendable {
    /// The move that leaves everything where it is.
    case none
    case slide(CGVector)
    /// About `center`, by `angle` in radians, -π...π.
    case turn(center: CGPoint, angle: Double)
    /// Over the line through `point` along `direction`.
    case mirror(point: CGPoint, direction: CGVector)
    /// Over the same, and `distance` along it.
    case glide(point: CGPoint, direction: CGVector, distance: Double)

    init(_ m: CGAffineTransform, tolerance: Double = 1e-6) {
        let t = CGVector(dx: m.tx, dy: m.ty)
        if m.a * m.d - m.b * m.c > 0 {
            let angle = Double(atan2(m.b, m.a))
            if abs(angle) < 1e-9 {
                self = t.length < tolerance ? .none : .slide(t)
                return
            }
            // The point it leaves: (I − R)c = t.
            let p = 1 - m.a, q = m.c, determinant = p * p + q * q
            self = .turn(center: CGPoint(x: (p * t.dx + q * t.dy) / determinant, y: (p * t.dy - q * t.dx) / determinant), angle: angle)
        } else {
            let half = Double(atan2(m.b, m.a)) / 2
            let direction = CGVector(dx: cos(half), dy: sin(half))
            let along = Double(t.dx * direction.dx + t.dy * direction.dy)
            let point = CGPoint(x: (t.dx - direction.dx * along) / 2, y: (t.dy - direction.dy * along) / 2)
            self = abs(along) < tolerance ? .mirror(point: point, direction: direction) : .glide(point: point, direction: direction, distance: along)
        }
    }

    /// Whether both are mirrors, or both glides, along one line.
    func isSameLine(as other: PlaneSymmetry, within near: Double) -> Bool {
        let p: CGPoint, d: CGVector, q: CGPoint, e: CGVector
        switch (self, other) {
        case (.mirror(let a, let b), .mirror(let x, let y)): (p, d, q, e) = (a, b, x, y)
        case (.glide(let a, let b, _), .glide(let x, let y, _)): (p, d, q, e) = (a, b, x, y)
        default: return false
        }
        return abs(d.dx * e.dy - d.dy * e.dx) < 1e-9 && abs((q.x - p.x) * d.dy - (q.y - p.y) * d.dx) < near
    }

    /// `point` brought by the shortest way to where it is its own image
    /// under each of `moves`: onto a mirror line, to a turning point, or
    /// where two mirror lines cross. Nil when there is no such place: a
    /// slide, a glide, two lines that don't cross, or more to hold it than
    /// two lines can.
    static func joined(_ point: CGPoint, underEach moves: [CGAffineTransform]) -> CGPoint? {
        var place = point
        var line: (point: CGPoint, direction: CGVector)?
        var isFixed = false
        for move in moves {
            switch PlaneSymmetry(move) {
            case .none:
                continue
            case .slide, .glide:
                return nil
            case .turn(let center, _):
                if isFixed {
                    guard (center - place).length < 1e-6 else { return nil }
                } else if let line {
                    let off = (center.x - line.point.x) * line.direction.dy - (center.y - line.point.y) * line.direction.dx
                    guard abs(off) < 1e-6 else { return nil }
                }
                place = center
                isFixed = true
            case .mirror(let on, let direction):
                let from = place - on
                let nearest = on + direction * Double(from.dx * direction.dx + from.dy * direction.dy)
                if isFixed {
                    guard (nearest - place).length < 1e-6 else { return nil }
                } else if let first = line {
                    let cross = first.direction.dx * direction.dy - first.direction.dy * direction.dx
                    guard abs(cross) > 1e-6 else { return nil }
                    let gap = on - first.point
                    place = first.point + first.direction * Double((gap.dx * direction.dy - gap.dy * direction.dx) / cross)
                    isFixed = true
                } else {
                    place = nearest
                    line = (on, direction)
                }
            }
        }
        return place
    }
}
