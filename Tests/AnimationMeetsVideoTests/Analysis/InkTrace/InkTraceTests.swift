import CoreGraphics
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Following a drawn outline (docs/mask-designer.md, "Following a line")
/// on a figure drawn here, whose true outline is known.
@Suite struct InkTraceTests {
    /// The figure with its line: what With Line should give.
    private func truth(_ outline: [CGPoint], line: Int) -> SubjectMatte { InkFigure.matte(outline).grown(by: line / 2) }

    private func traced(_ image: CGImage, _ outline: [CGPoint], off: Double, reach: Double, edge: InkTrace.Edge = .withLine, width: Double = InkTrace.defaultLineWidth) throws -> SubjectMatte {
        let trace = InkTrace(InkFigure.picture(image), lineWidth: width)
        let loop = try #require(trace.loop(along: InkFigure.drag(outline, off: off), reach: reach))
        return trace.area(of: loop, edge: edge)
    }

    @Test func aDragOffTheLineFindsIt() throws {
        let outline = InkFigure.outline()
        let found = try traced(InkFigure.image(), outline, off: 8, reach: 14)
        #expect(found.overlap(with: truth(outline, line: 2)) > 0.985)
        // Far better than the drag itself.
        #expect(InkFigure.matte(InkFigure.drag(outline, off: 8)).overlap(with: truth(outline, line: 2)) < 0.96)
    }

    @Test func aBreakInTheLineIsBridged() throws {
        let outline = InkFigure.outline()
        let found = try traced(InkFigure.image(isBroken: true), outline, off: 6, reach: 14)
        #expect(found.overlap(with: truth(outline, line: 2)) > 0.975)
    }

    @Test func theEdgeSaysWhetherTheLineGoesWithIt() throws {
        let outline = InkFigure.outline(), image = InkFigure.image(line: 5)
        func area(_ edge: InkTrace.Edge) throws -> Int {
            try traced(image, outline, off: 5, reach: 14, edge: edge, width: 16).values.count { $0 > 127 }
        }
        let with = try area(.withLine), middle = try area(.middle), without = try area(.withoutLine)
        #expect(with > middle)
        #expect(middle > without)
        // The two sides are a line's width apart all the way round.
        let round = TraceTool.length(of: outline + [outline[0]])
        let width = Double(with - without) / round
        #expect(width > 3)
        #expect(width < 8)
    }

    @Test func onBlackTheOutlineIsNotLostInTheBackground() throws {
        let outline = InkFigure.outline()
        let found = try traced(InkFigure.image(blackBehind: true), outline, off: 6, reach: 12)
        // The line can't be told from what is behind it: the figure is
        // what shows.
        #expect(found.overlap(with: InkFigure.matte(outline)) > 0.96)
    }

    @Test func theRestOfTheWayRoundIsFound() throws {
        let outline = InkFigure.outline(), trace = InkTrace(InkFigure.picture(InkFigure.image()))
        let part = Array(InkFigure.drag(outline, off: 5).prefix(30))
        let way = try #require(trace.path(along: part, reach: 12))
        let rest = try #require(trace.finish(way))
        let whole = SubjectMatte(
            width: trace.width, height: trace.height, values: InkTrace.filled(way + rest, width: trace.width, height: trace.height)
        )
        #expect(whole.overlap(with: InkFigure.matte(outline)) > 0.95)
    }

    @Test func aClickTracesNothing() {
        let trace = InkTrace(InkFigure.picture(InkFigure.image()))
        #expect(trace.loop(along: [], reach: 12) == nil)
        #expect(trace.loop(along: [CGPoint(x: 100, y: 100)], reach: 12) == nil)
    }

    @Test func thePathFittedKeepsTheShapeInFewPoints() throws {
        let outline = InkFigure.outline(), matte = InkFigure.matte(outline)
        let path = try #require(OutlineFitting.path(around: matte))
        #expect(path.closed)
        #expect(path.vertices.count < 80)
        #expect(InkFigure.matte(path).overlap(with: matte) > 0.985)
    }

    // MARK: The next drawing

    private func carried(to next: CGImage, _ outline: [CGPoint]) -> (points: [CGPoint], loop: InkTrace.Loop?) {
        let picture = InkFigure.picture(next)
        let points = OutlineCarrying.carried(outline, inside: InkFigure.matte(outline), from: InkFigure.picture(InkFigure.image()), to: picture)
        return (points, InkTrace(picture).loop(along: points, reach: 12))
    }

    @Test func theOutlineIsFoundWhereTheFigureMovedTo() throws {
        let center = CGPoint(x: 338, y: 182)
        let moved = InkFigure.outline(center: center, size: 1.05)
        let found = carried(to: InkFigure.image(center: center, size: 1.05), InkFigure.outline())
        let loop = try #require(found.loop)
        #expect(loop.onLine >= OutlineCarrying.sure)
        let area = SubjectMatte(
            width: InkFigure.width, height: InkFigure.height,
            values: InkTrace.filled(loop.points, width: InkFigure.width, height: InkFigure.height)
        )
        #expect(area.overlap(with: InkFigure.matte(moved)) > 0.96)
        // Where it was, it would be well off.
        #expect(InkFigure.matte(InkFigure.outline()).overlap(with: InkFigure.matte(moved)) < 0.85)
    }

    @Test func aFigureThatIsGoneIsNotSure() {
        let found = carried(to: InkFigure.image(hasFigure: false), InkFigure.outline())
        #expect((found.loop?.onLine ?? 0) < OutlineCarrying.sure)
    }
}
