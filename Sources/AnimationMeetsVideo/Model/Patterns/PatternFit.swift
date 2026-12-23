import CoreGraphics
import CoreMedia
import Foundation

/// The smallest cell of a layout that holds a shape and the Spacing round it
/// (docs/pattern-designer.md, "Sizing the cell to the art"), for Fit Cell to
/// Art and Follow Art. What is free and isn't a size (Stagger, Lean, Point)
/// stays as it is.
struct PatternFit: Equatable, Sendable {
    var cell: PatternCell
    /// Where its Center goes, in the shape's own space.
    var center: CGPoint
    /// Whether the shape reaches every side; what the layout leaves free
    /// may not allow it.
    var isExact: Bool

    /// Nil where `points`, the shape's corners, have no size to fit.
    init?(_ layout: PatternLayout, _ cell: PatternCell, around points: [CGPoint], spacing: Double) {
        guard points.count > 1 else { return nil }
        var fitted = cell.limited
        func holding(_ like: PatternCell) -> Holding? { Holding(PatternGeometry(layout, like).corners, points, spacing: spacing) }

        if layout.hasSize {
            fitted.size = 1000
            guard let held = holding(fitted) else { return nil }
            fitted.size = 1000 * held.scale
        } else if layout.freeValues.contains(.point) {
            // A hexagon's height and width each make the other smaller: the
            // proportion whose cell has the least area.
            func area(_ proportion: Double) -> Double {
                var like = fitted
                (like.width, like.height) = (1000 * exp(proportion / 2), 1000 * exp(-proportion / 2))
                return holding(like).map { $0.scale * $0.scale } ?? .infinity
            }
            let steps = 60, widest = 4.0
            guard let best = (0...steps).map({ widest * (2 * Double($0) / Double(steps) - 1) }).min(by: { area($0) < area($1) }) else { return nil }
            var (low, high) = (best - 2 * widest / Double(steps), best + 2 * widest / Double(steps))
            for _ in 0..<40 {
                let third = (high - low) / 3
                if area(low + third) <= area(high - third) { high -= third } else { low += third }
            }
            let proportion = (low + high) / 2
            (fitted.width, fitted.height) = (1000 * exp(proportion / 2), 1000 * exp(-proportion / 2))
            guard let held = holding(fitted) else { return nil }
            fitted.width *= held.scale
            fitted.height *= held.scale
        } else {
            // Level above and below, and at the Lean on either side.
            let lean = layout.freeValues.contains(.lean) ? fitted.lean * .pi / 180 : 0
            let ys = points.map { Double($0.y) }, across = points.map { Double($0.x) - Double($0.y) * tan(lean) }
            guard let top = ys.min(), let bottom = ys.max(), let left = across.min(), let right = across.max() else { return nil }
            fitted.height = bottom - top + 2 * spacing
            fitted.width = right - left + 2 * spacing / cos(lean)
        }
        guard fitted.width.isFinite, fitted.height.isFinite, fitted.size.isFinite else { return nil }
        self.cell = fitted.limited
        guard let held = holding(self.cell) else { return nil }
        center = held.center
        isExact = held.isTouchedAllRound
    }

    /// How much larger a shape of a cell has to be to hold some points, and
    /// where its middle then goes.
    private struct Holding {
        var scale: Double
        var center: CGPoint
        var isTouchedAllRound: Bool

        /// `corners` go round clockwise as seen, about the middle.
        init?(_ corners: [CGPoint], _ points: [CGPoint], spacing: Double) {
            // Each side as a line: `out`, square to it, how far it is from
            // the middle, and how far out the points reach.
            var sides: [(x: Double, y: Double, far: Double, reach: Double)] = []
            for index in corners.indices {
                let a = corners[index], edge = corners[(index + 1) % corners.count] - a, length = Double(edge.length)
                guard length > 1e-9 else { continue }
                let x = Double(edge.dy) / length, y = -Double(edge.dx) / length
                let reach = points.reduce(-Double.infinity) { max($0, Double($1.x) * x + Double($1.y) * y) }
                sides.append((x, y, Double(a.x) * x + Double(a.y) * y, reach + spacing))
            }
            guard sides.count > 2 else { return nil }
            let size = max(1, sides.map { abs($0.reach) }.max() ?? 1)
            // scale × far + out · center ≥ reach for every side: the least
            // scale is where three of them just hold.
            var least: Double?
            func holds(_ scale: Double, _ x: Double, _ y: Double) -> Bool {
                sides.allSatisfy { scale * $0.far + $0.x * x + $0.y * y > $0.reach - 1e-9 * size }
            }
            for i in sides.indices {
                for j in sides.indices where j > i {
                    for k in sides.indices where k > j {
                        let (a, b, c) = (sides[i], sides[j], sides[k])
                        func determinant(_ p: (Double, Double, Double), _ q: (Double, Double, Double), _ r: (Double, Double, Double)) -> Double {
                            p.0 * (q.1 * r.2 - q.2 * r.1) - p.1 * (q.0 * r.2 - q.2 * r.0) + p.2 * (q.0 * r.1 - q.1 * r.0)
                        }
                        let whole = determinant((a.far, a.x, a.y), (b.far, b.x, b.y), (c.far, c.x, c.y))
                        guard abs(whole) > 1e-9 else { continue }
                        let scale = determinant((a.reach, a.x, a.y), (b.reach, b.x, b.y), (c.reach, c.x, c.y)) / whole
                        let x = determinant((a.far, a.reach, a.y), (b.far, b.reach, b.y), (c.far, c.reach, c.y)) / whole
                        let y = determinant((a.far, a.x, a.reach), (b.far, b.x, b.reach), (c.far, c.x, c.reach)) / whole
                        if scale < least ?? .infinity, holds(scale, x, y) { least = scale }
                    }
                }
            }
            guard let least else { return nil }
            scale = least
            // Where there is room to spare one way, in the middle of it.
            var ends: [(x: Double, y: Double)] = []
            for i in sides.indices {
                for j in sides.indices where j > i {
                    let (a, b) = (sides[i], sides[j])
                    let whole = a.x * b.y - a.y * b.x
                    guard abs(whole) > 1e-9 else { continue }
                    let p = a.reach - least * a.far, q = b.reach - least * b.far
                    let x = (p * b.y - a.y * q) / whole, y = (a.x * q - p * b.x) / whole
                    guard sides.allSatisfy({ least * $0.far + $0.x * x + $0.y * y > $0.reach - 1e-7 * size }) else { continue }
                    if !ends.contains(where: { hypot($0.x - x, $0.y - y) < 1e-6 * size }) { ends.append((x, y)) }
                }
            }
            guard let xs = Self.middle(ends.map(\.x)), let ys = Self.middle(ends.map(\.y)) else { return nil }
            center = CGPoint(x: xs, y: ys)
            isTouchedAllRound = sides.allSatisfy { least * $0.far + $0.x * xs + $0.y * ys < $0.reach + 1e-5 * size }
        }

        private static func middle(_ values: [Double]) -> Double? {
            guard let low = values.min(), let high = values.max() else { return nil }
            return (low + high) / 2
        }
    }
}

extension CGPath {
    /// The corners of its curves cut into lines no farther from them than
    /// `fine`.
    func corners(fine: Double = 0.05) -> [CGPoint] {
        var points: [CGPoint] = []
        flattened(threshold: fine).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: points.append(element.pointee.points[0])
            default: break
            }
        }
        return points
    }
}

extension PatternSetup {
    /// Fit Cell to Art: the cell the smallest of its layout's shape that
    /// holds `points`, corners of the art measured from the middle of the
    /// frame, and the Spacing, with its Center the art's. No clip is moved.
    /// Keyframed controls get a keyframe at `time`. Whether every side
    /// reaches the art; nil, changing nothing, where there is none.
    @discardableResult
    mutating func fitCell(to points: [CGPoint], at time: CMTime) -> Bool? {
        let now = resolved(at: time)
        guard let fit = PatternFit(layout, now.cell, around: points, spacing: now.spacing) else { return nil }
        func settled(_ value: Double) -> Double { (value * 1e6).rounded() / 1e6 }
        cell.setNumbers(.cellCenter, [settled(fit.center.x), settled(fit.center.y)], at: time)
        // Follow Art has the last word on its size.
        if !now.followsArt {
            if layout.hasSize {
                cell.setNumbers(.cellSide, [settled(fit.cell.size)], at: time)
            } else {
                cell.setNumbers(.cellSize, [settled(fit.cell.width), settled(fit.cell.height)], at: time)
            }
        }
        return fit.isExact
    }

    /// The same with its cell the size it has in one frame of Follow Art,
    /// set by hand and still, for a drag to work beside.
    func holdingCell(_ size: PatternCell) -> PatternSetup {
        var held = self
        held.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.off.rawValue }
        held.cell.changeControl(.cellSize) { $0.enabled = true; $0.number = AnimatedValue(ComponentValue(values: [size.width, size.height])) }
        held.cell.changeControl(.cellSide) { $0.enabled = true; $0.number = AnimatedValue(ComponentValue(values: [size.size])) }
        return held
    }
}

extension Effect {
    /// Writes all of a control's numbers as typing them does: a keyframe at
    /// `time` where it is animated.
    mutating func setNumbers(_ kind: ControlKind, _ values: [Double], at time: CMTime) {
        if control(kind) == nil { addControl(kind) }
        changeControl(kind) { control in
            control.enabled = true
            control.number.set(ComponentValue(values: values), at: time)
        }
    }
}
