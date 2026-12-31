import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A drawn outline moved onto the lines near it (docs/mask-designer.md,
/// "Snapping a mask to lines").
@Suite struct LineSnappingTests {
    private func path(_ points: [CGPoint]) -> FreePath { FreePath(vertices: points.map { .init($0) }, closed: true) }

    private func snap(_ path: FreePath, _ image: CGImage, reach: Double = 16, side: LineSnapping.Side = .around) -> LineSnapping.Snapped? {
        LineSnapping(InkFigure.picture(image), tuning: InkTrace.Tuning()).snapped(path, reach: reach, side: side)
    }

    /// Off by up to 6 pixels all round, it ends on the line, with fewer
    /// points than a trace of every pixel.
    @Test func aRoughOutlineEndsOnTheLine() throws {
        let outline = InkFigure.outline(), rough = path(InkFigure.drag(outline, off: 6))
        let truth = InkFigure.matte(outline).grown(by: 1)
        let found = try #require(snap(rough, InkFigure.image()))
        let after = InkFigure.matte(found.path).overlap(with: truth), before = InkFigure.matte(rough).overlap(with: truth)
        #expect(after > 0.97)
        #expect(after > before)
        #expect(found.onLine > 0.9)
        #expect(found.path.closed)
        #expect(found.path.vertices.count < 80)
        #expect(LineSnapping.crossings(of: found.path).isEmpty)
    }

    /// The line itself goes with what is inside, or outside, or half each.
    @Test func theSideSaysWhoKeepsTheLine() throws {
        let rough = path(InkFigure.drag(InkFigure.outline(), off: 4)), image = InkFigure.image(line: 6)
        func area(_ side: LineSnapping.Side) throws -> Double {
            let found = try #require(snap(rough, image, side: side))
            return Double(InkFigure.matte(found.path).values.reduce(0) { $0 + ($1 > 127 ? 1 : 0) })
        }
        let around = try area(.around), middle = try area(.middle), within = try area(.within)
        #expect(around > middle)
        #expect(middle > within)
    }

    /// Where it cuts across with no line near, it stays as drawn.
    @Test func whatHasNoLineNearStaysAsDrawn() throws {
        let outline = InkFigure.outline(center: CGPoint(x: 320, y: 190))
        // The bottom half of the figure, closed straight across its middle
        // and well above the folds' ends.
        let lower = outline.filter { $0.y > 232 }.sorted { $0.x > $1.x }
        let left = try #require(lower.last), right = try #require(lower.first)
        let drawn = path(stride(from: 0, to: lower.count, by: 6).map { CGPoint(x: lower[$0].x, y: lower[$0].y + 4) })
        let found = try #require(snap(drawn, InkFigure.image(), reach: 8))
        #expect(found.onLine < 0.9)
        // Halfway along the closing edge.
        let middle = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2 + 4)
        let nearest = TraceTool.points(along: found.path).map { abs($0.y - middle.y) + abs($0.x - middle.x) }.min() ?? 99
        let was = TraceTool.points(along: drawn).map { abs($0.y - middle.y) + abs($0.x - middle.x) }.min() ?? 0
        #expect(abs(nearest - was) < 12)
    }

    /// A long outline that would cross itself in one place, however near lines
    /// are looked for, is let go of there and not all round.
    @Test func aCrossingIsLeftAsDrawnAndTheRestSnapped() throws {
        let outline = InkFigure.outline()
        let rough = path(stride(from: 0, to: outline.count, by: 6).enumerated().map { i, at in
            let across = sin(Double(i * i * 7 + i * 143)), down = cos(Double(i * i * 5 + i * 187))
            return CGPoint(x: outline[at].x + 7 * across, y: outline[at].y + 7 * down)
        })
        #expect(LineSnapping.crossings(of: rough).isEmpty)
        let found = try #require(snap(rough, InkFigure.image()))
        #expect(LineSnapping.crossings(of: found.path).isEmpty)
        #expect(found.onLine > 0.8)
        let truth = InkFigure.matte(outline).grown(by: 1)
        #expect(InkFigure.matte(found.path).overlap(with: truth) > 0.97)
    }

    @Test func withoutLinesThereIsNothingToSnapTo() {
        let rough = path(InkFigure.drag(InkFigure.outline(), off: 4))
        #expect(snap(rough, InkFigure.image(hasFigure: false)) == nil)
        #expect(snap(FreePath(), InkFigure.image()) == nil)
    }

    @Test func crossingsAreCounted() {
        let square = path([CGPoint(x: 0, y: 0), CGPoint(x: 90, y: 0), CGPoint(x: 90, y: 90), CGPoint(x: 0, y: 90)])
        let bow = path([CGPoint(x: 0, y: 0), CGPoint(x: 90, y: 90), CGPoint(x: 90, y: 0), CGPoint(x: 0, y: 90)])
        #expect(LineSnapping.crossings(of: square).isEmpty)
        #expect(!LineSnapping.crossings(of: bow).isEmpty)
    }
}
