import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Fit Cell to Art's cell (docs/pattern-designer.md, "Sizing the cell to the
/// art").
struct PatternFitTests {
    /// An uneven shape away from the middle.
    private static let art = [CGPoint(x: 100, y: 40), CGPoint(x: 310, y: 90), CGPoint(x: 260, y: 170), CGPoint(x: 130, y: 150)]

    private static func start(_ layout: PatternLayout) -> PatternCell {
        PatternCell(width: 300, height: 200, stagger: 0.3, lean: 20, point: 0.3, size: 90)
    }

    /// How far inside its cell the shape's nearest corner to a side is.
    private static func room(_ fit: PatternFit, _ layout: PatternLayout, _ points: [CGPoint]) -> Double {
        let geometry = PatternGeometry(layout, fit.cell)
        return points.map { geometry.depth(of: CGPoint(x: $0.x - fit.center.x, y: $0.y - fit.center.y)) }.min() ?? -1
    }

    @Test(arguments: PatternLayout.allCases) func itHoldsTheArtWithTheSpacing(_ layout: PatternLayout) throws {
        for spacing in [0.0, 12, -6] {
            let fit = try #require(PatternFit(layout, Self.start(layout), around: Self.art, spacing: spacing))
            #expect(abs(Self.room(fit, layout, Self.art) - spacing) < 1e-4, "\(spacing)")
        }
    }

    /// No smaller cell of the shape would do, wherever it was put.
    @Test(arguments: PatternLayout.allCases) func noSmallerCellHoldsIt(_ layout: PatternLayout) throws {
        let fit = try #require(PatternFit(layout, Self.start(layout), around: Self.art, spacing: 0))
        let area = PatternGeometry(layout, fit.cell).cellArea
        var numbers = SeededGenerator(state: 7)
        for _ in 0..<400 {
            var cell = fit.cell
            let much = 0.99 as Double
            if layout.hasSize { cell.size *= much } else {
                let stretch = Double.random(in: 0.7...1.4, using: &numbers)
                cell.width *= stretch * much
                cell.height *= much / stretch
            }
            let geometry = PatternGeometry(layout, cell)
            #expect(geometry.cellArea < area)
            let x = fit.center.x + Double.random(in: -20...20, using: &numbers), y = fit.center.y + Double.random(in: -20...20, using: &numbers)
            #expect(!Self.art.allSatisfy { geometry.depth(of: CGPoint(x: $0.x - x, y: $0.y - y)) > -1e-9 })
        }
    }

    @Test func aWideShapeInASquareIsInItsMiddle() throws {
        let wide = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 50), CGPoint(x: 0, y: 50)]
        let square = try #require(PatternFit(.pinwheel, PatternCell(), around: wide, spacing: 0))
        #expect(abs(square.cell.size - 200) < 1e-6 && !square.isExact)
        #expect(abs(square.center.x - 100) < 1e-4 && abs(square.center.y - 25) < 1e-4)
        let grid = try #require(PatternFit(.grid, PatternCell(), around: wide, spacing: 10))
        #expect(abs(grid.cell.width - 220) < 1e-6 && abs(grid.cell.height - 70) < 1e-6 && grid.isExact)
        #expect(PatternFit(.grid, PatternCell(), around: [], spacing: 0) == nil)
    }

    @Test func fittingWritesTheCellAndItsCenter() throws {
        var setup = PatternSetup(layout: .grid)
        #expect(setup.fitCell(to: Self.art, at: .zero) == true)
        let now = setup.resolved(at: .zero)
        #expect(now.cell.width == 210 && now.cell.height == 130 && now.center == CGPoint(x: 205, y: 105))
        // Keyframed, it is a keyframe at the playhead.
        let later = CMTime(value: 1, timescale: 1)
        setup.cell.changeControl(.cellSize) { $0.number = AnimatedValue(ComponentValue(values: [50, 50]), keyframes: [Keyframe(time: .zero, value: ComponentValue(values: [50, 50]))]) }
        setup.fitCell(to: Self.art, at: later)
        #expect(setup.resolved(at: .zero).cell.width == 50 && setup.resolved(at: later).cell.width == 210)
        // Following the art, only its place is set by hand.
        setup.cell.changeControl(.cellFollowsArt) { $0.choice = OnOff.on.rawValue }
        setup.fitCell(to: Self.art.map { CGPoint(x: $0.x * 2, y: $0.y) }, at: later)
        #expect(setup.resolved(at: later).cell.width == 210 && setup.resolved(at: later).center.x == 410)
        #expect(setup.holdingCell(PatternCell(width: 77, height: 88)).resolved(at: later).followsArt == false)
        #expect(setup.holdingCell(PatternCell(width: 77, height: 88)).resolved(at: later).cell.width == 77)
    }
}
