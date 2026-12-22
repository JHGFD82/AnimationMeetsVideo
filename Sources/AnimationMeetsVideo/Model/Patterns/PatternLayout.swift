import CoreGraphics
import Foundation

/// The rule that places a pattern's instances (docs/pattern-designer.md,
/// "Layouts"): which slides, turns and flips carry one cell to the next.
/// Between them they give all 17 symmetries of the plane.
enum PatternLayout: String, CaseIterable, Sendable {
    case grid, halfTurn, hexagon, hexagonHalfTurn
    case mirror, glide, mirrorAndGlide
    case doubleMirror, mirrorAndTurn, doubleGlide, threeMirrors
    case pinwheel, quarterMirror, squareKaleidoscope
    case threeTurn, triangleMirror, threeTurnAndMirror
    case sixTurn, kaleidoscope

    var name: String {
        switch self {
        case .grid: "Grid"
        case .halfTurn: "Half Turn"
        case .hexagon: "Hexagon"
        case .hexagonHalfTurn: "Hexagon Half Turn"
        case .mirror: "Mirror"
        case .glide: "Glide"
        case .mirrorAndGlide: "Mirror and Glide"
        case .doubleMirror: "Double Mirror"
        case .mirrorAndTurn: "Mirror and Turn"
        case .doubleGlide: "Double Glide"
        case .threeMirrors: "Three Mirrors"
        case .pinwheel: "Pinwheel"
        case .quarterMirror: "Quarter Mirror"
        case .squareKaleidoscope: "Square Kaleidoscope"
        case .threeTurn: "Three Turn"
        case .triangleMirror: "Triangle Mirror"
        case .threeTurnAndMirror: "Three Turn and Mirror"
        case .sixTurn: "Six Turn"
        case .kaleidoscope: "Kaleidoscope"
        }
    }

    /// The symmetry it has, by the name crystallographers use.
    var group: String {
        switch self {
        case .grid, .hexagon: "p1"
        case .halfTurn, .hexagonHalfTurn: "p2"
        case .mirror: "pm"
        case .glide: "pg"
        case .mirrorAndGlide: "cm"
        case .doubleMirror: "pmm"
        case .mirrorAndTurn: "pmg"
        case .doubleGlide: "pgg"
        case .threeMirrors: "cmm"
        case .pinwheel: "p4"
        case .quarterMirror: "p4g"
        case .squareKaleidoscope: "p4m"
        case .threeTurn: "p3"
        case .triangleMirror: "p3m1"
        case .threeTurnAndMirror: "p31m"
        case .sixTurn: "p6"
        case .kaleidoscope: "p6m"
        }
    }

    /// The numbers of the cell this layout leaves free; the others do
    /// nothing in it.
    var freeValues: [PatternCell.Value] {
        switch self {
        case .grid, .halfTurn: [.width, .height, .stagger, .lean]
        case .hexagon, .hexagonHalfTurn: [.width, .height, .point]
        case .mirror, .glide, .mirrorAndGlide, .doubleMirror, .mirrorAndTurn, .doubleGlide, .threeMirrors: [.width, .height]
        default: [.size]
        }
    }

    /// Whether the cell has one free Size in place of a width and a height.
    var hasSize: Bool { freeValues == [.size] }
}

/// The plain shape one instance has room in, by the numbers the person
/// sets. Which of them count is the layout's (`PatternLayout.freeValues`).
/// In pixels of the pattern's frame.
struct PatternCell: Equatable, Sendable {
    enum Value: String, CaseIterable, Sendable {
        case width, height, stagger, lean, point, size

        /// What it can be: a cell of no size, or lying flat, has no room.
        var range: ClosedRange<Double> {
            switch self {
            case .width, .height, .size: 1...100_000
            case .stagger: -1...1
            case .lean: -75...75
            case .point: 0...0.5
            }
        }
    }

    /// What Stagger slides.
    enum StaggerAxis: String, CaseIterable, Sendable {
        /// Each row along from the one above it, by a part of the width.
        case rows
        /// Each column down from the one to its left, by a part of the height.
        case columns
    }

    var width = 480.0
    var height = 270.0
    /// A part of the width or the height: 0.5 of rows is Brick, of columns
    /// Half Drop.
    var stagger = 0.0
    var staggerAxis = StaggerAxis.rows
    /// How far the sides are from upright, in degrees: the foot of the cell
    /// goes right.
    var lean = 0.0
    /// How much of a hexagon's height its slanted top takes.
    var point = 0.25
    /// The length of a side, for the layouts with one: of the square, the
    /// regular hexagon and the equilateral triangle; an equal side of
    /// Square Kaleidoscope's triangle, the long side of Three Turn and
    /// Mirror's, the longer side at the right angle of Kaleidoscope's.
    var size = 270.0

    subscript(value: Value) -> Double {
        get {
            switch value {
            case .width: width
            case .height: height
            case .stagger: stagger
            case .lean: lean
            case .point: point
            case .size: size
            }
        }
        set {
            switch value {
            case .width: width = newValue
            case .height: height = newValue
            case .stagger: stagger = newValue
            case .lean: lean = newValue
            case .point: point = newValue
            case .size: size = newValue
            }
        }
    }

    /// The cell with every number in its range, so it always has one that
    /// leaves no gaps.
    var limited: PatternCell {
        var cell = self
        for value in Value.allCases {
            let number = self[value]
            cell[value] = number.isFinite ? number.clamped(between: value.range.lowerBound, and: value.range.upperBound) : PatternCell()[value]
        }
        return cell
    }

    /// A quarter of `frame`, as a new pattern's.
    static func first(in frame: CGSize) -> PatternCell {
        PatternCell(width: Double(frame.width) / 4, height: Double(frame.height) / 4, size: Double(min(frame.width, frame.height)) / 4)
    }
}

/// Names for Grid at settings people know by name.
enum GridStyle: String, CaseIterable, Sendable {
    case grid, brick, halfDrop

    var name: String {
        switch self {
        case .grid: "Grid"
        case .brick: "Brick"
        case .halfDrop: "Half Drop"
        }
    }

    /// Sets the Stagger the name stands for, and nothing else.
    func apply(to cell: inout PatternCell) {
        cell.stagger = self == .grid ? 0 : 0.5
        cell.staggerAxis = self == .halfDrop ? .columns : .rows
    }

    /// The name `cell`'s numbers match, else Grid.
    static func matching(_ cell: PatternCell) -> GridStyle {
        guard abs(abs(cell.stagger) - 0.5) < 1e-6 else { return .grid }
        return cell.staggerAxis == .rows ? .brick : .halfDrop
    }
}
