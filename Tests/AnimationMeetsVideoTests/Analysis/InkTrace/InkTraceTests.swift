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

    /// A dark thing on a dark ground, with a step between them no stronger
    /// than `step`, and the share of its edge that counts as a line.
    private func foundOfAStep(_ step: Int, sensitivity: Double) -> Double {
        let width = 200, height = 120, edge = 100
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = UInt8(x < edge ? 40 : 40 + step) }
            }
        }
        let trace = InkTrace(
            SubjectPicture(width: width, height: height, pixels: pixels), tuning: InkTrace.Tuning(sensitivity: sensitivity)
        )
        return trace.share(of: (20..<100).map { SIMD2(Int32(edge), Int32($0)) })
    }

    /// Sensitivity says how faint an edge counts: one of 12 levels, as
    /// dark hair on a dark ground has, only when it is turned up, and one
    /// of 40 until it is turned down.
    @Test func sensitivitySaysHowFaintALineCounts() {
        #expect(foundOfAStep(12, sensitivity: 0.5) == 0)
        #expect(foundOfAStep(12, sensitivity: 1) == 1)
        #expect(foundOfAStep(40, sensitivity: 0.5) == 1)
        #expect(foundOfAStep(40, sensitivity: 0) == 0)
        #expect(InkTrace.Tuning().faintest == 36)
    }

    /// A point put beside a line is gone to and left again, not reached by
    /// a spur from the line and back.
    @Test func aPointOffTheLineIsGoneThroughWithoutASpur() throws {
        // A level line across the picture at 60, and a point 14 under it.
        let width = 240, height = 120
        var pixels = [UInt8](repeating: 230, count: width * height * 4)
        for y in 59...61 { for x in 0..<width { for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = 0 } } }
        let trace = InkTrace(SubjectPicture(width: width, height: height, pixels: pixels))
        let start = CGPoint(x: 20, y: 60), off = CGPoint(x: 120, y: 74), end = CGPoint(x: 220, y: 60)
        #expect(trace.fixed(near: off, reach: 4) == off)
        func along(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            (1..<20).map { CGPoint(x: a.x + (b.x - a.x) * Double($0) / 20, y: a.y + (b.y - a.y) * Double($0) / 20) }
        }
        let there = try #require(trace.way(from: start, by: along(start, off), to: off, reach: 24))
        let back = try #require(trace.way(from: off, by: along(off, end), to: end, reach: 24))
        #expect(there.last == SIMD2(120, 74) && back.first == SIMD2(120, 74))
        // Where each leaves the line, well apart: a spur would leave and
        // come back at one place.
        let leaves = there.last { $0.y <= 61 }?.x ?? 0, returns = back.first { $0.y <= 61 }?.x ?? 0
        #expect(returns - leaves >= 14, "\(leaves) to \(returns)")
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

    /// A drag followed as it grows, going on from what was found, finds
    /// the line that following it whole does.
    @Test func aGrowingDragIsFollowedAsAWholeOneIs() throws {
        let trace = InkTrace(InkFigure.picture(InkFigure.image()))
        let drag = Array(InkFigure.drag(InkFigure.outline(), off: 6).prefix(40))
        var following = InkTrace.Following(reach: 14)
        var found: [SIMD2<Int32>]?
        for count in stride(from: 2, through: drag.count, by: 3) { found = trace.path(along: Array(drag.prefix(count)), continuing: &following) }
        found = trace.path(along: drag, continuing: &following)
        #expect(found != nil && found == trace.path(along: drag, reach: 14))
        // Going back over it keeps what comes before.
        let shorter = Array(drag.prefix(25))
        #expect(trace.path(along: shorter, continuing: &following) == trace.path(along: shorter, reach: 14))
    }

    /// The line runs on to the pointer rather than stopping a reach short,
    /// and with the pointer past the frame, along its edge to there.
    @Test func theLineEndsAtThePointerEvenPastTheFrame() throws {
        let trace = InkTrace(InkFigure.picture(InkFigure.image()))
        let outside = stride(from: 40.0, through: 300, by: 4).map { CGPoint(x: $0, y: -50) }
        let way = try #require(trace.path(along: outside, reach: 24))
        let end = try #require(way.last)
        #expect(end.y == 0)
        #expect(abs(Double(end.x) - 300) <= 2)
        #expect(way.allSatisfy { $0.y == 0 })
    }

    // MARK: Brushing over

    /// Brushing back and forth over a stretch leaves the drag as its last
    /// pass: once along, not there and back.
    @Test func brushingOverAStretchAgainRedrawsIt() {
        func along(_ from: Double, _ to: Double, y: Double) -> [CGPoint] {
            stride(from: from, through: to, by: from < to ? 3 : -3).map { CGPoint(x: $0, y: y) }
        }
        let drag = along(0, 200, y: 0) + along(197, 120, y: 4) + along(123, 300, y: 2)
        let kept = InkTrace.retraced(drag, near: 12)
        // It goes one way only, and the last pass is the one kept.
        let steps = zip(kept, kept.dropFirst()).map { $1.x - $0.x }
        #expect(steps.allSatisfy { $0 > 0 })
        #expect(kept.last == CGPoint(x: 300, y: 2))
        #expect(kept.contains { $0.x > 140 && $0.x < 190 && $0.y == 2 })
        #expect(!kept.contains { $0.x > 140 && $0.x < 190 && $0.y == 0 })
    }

    /// Going back is against the way the drag went, near where it went: a
    /// loop overshooting its start, a corner and a spike wider than the
    /// brush are all kept.
    @Test func whatIsNotGoingBackIsKept() {
        let ring = (0..<360).map { CGPoint(x: 100 * cos(Double($0) * .pi / 180), y: 100 * sin(Double($0) * .pi / 180)) }
        let overshot = ring + ring.prefix(40)
        #expect(InkTrace.retraced(overshot, near: 12).count == overshot.count)
        let across = stride(from: 0.0, through: 100, by: 3).map { CGPoint(x: $0, y: 0) }
        let corner = across + stride(from: 3.0, through: 100, by: 3).map { CGPoint(x: 100, y: $0) }
        #expect(InkTrace.retraced(corner, near: 12).count == corner.count)
        #expect(InkTrace.retraced(spike(width: 20), near: 12).count == spike(width: 20).count)
        // Narrower than the brush, it is brushed over: a click at its tip
        // keeps it.
        #expect(InkTrace.retraced(spike(width: 6), near: 12).count < spike(width: 6).count / 2)
    }

    private func spike(width: Double) -> [CGPoint] {
        let out = stride(from: 0.0, through: 150, by: 3).map { CGPoint(x: $0, y: 0) }
        return out + stride(from: 150.0, through: 0, by: -3).map { CGPoint(x: $0, y: width) }
    }

    /// A picture drawn in black on white, in the picture's rows.
    private func drawn(_ draw: (CGContext) -> Void) throws -> InkTrace {
        let context = try #require(CGContext(
            data: nil, width: InkFigure.width, height: InkFigure.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: InkFigure.width, height: InkFigure.height))
        context.translateBy(x: 0, y: CGFloat(InkFigure.height))
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(gray: 0, alpha: 1)
        context.setLineWidth(3)
        draw(context)
        let image = try #require(context.makeImage())
        return InkTrace(InkFigure.picture(image))
    }

    /// A lock of hair: two strokes meeting at a tip, open at its root.
    private func lock() throws -> InkTrace {
        try drawn { context in
            context.addLines(between: [CGPoint(x: 100, y: 180), CGPoint(x: 420, y: 200), CGPoint(x: 100, y: 220)])
            context.strokePath()
        }
    }

    /// Clicked at the tip of a lock, the way goes out along one side to the
    /// tip and back along the other, however near the two sides come.
    @Test func aClickAtTheTipOfALockKeepsBothSides() throws {
        let trace = try lock()
        let tip = trace.fixed(near: CGPoint(x: 426, y: 201), reach: 24)
        #expect(abs(tip.x - 420) <= 3)
        let start = trace.fixed(near: CGPoint(x: 120, y: 176), reach: 24)
        let out = stride(from: 120.0, through: 410, by: 3).map { CGPoint(x: $0, y: 176 + ($0 - 100) * 0.0625) }
        let back = stride(from: 410.0, through: 130, by: -3).map { CGPoint(x: $0, y: 224 - ($0 - 100) * 0.0625) }
        let end = trace.fixed(near: CGPoint(x: 120, y: 224), reach: 24)
        let there = try #require(trace.way(from: start, by: out, to: tip, reach: 24))
        let again = try #require(trace.way(from: tip, by: back, to: end, reach: 24))
        #expect(there.last == Self.pixel(tip))
        #expect(again.first == Self.pixel(tip))
        // Both sides, all the way, on the lines.
        #expect(again.contains { $0.x < 200 && $0.y > 205 })
        #expect(trace.share(of: there + again) > 0.95)
        let loop = try #require(trace.loop(joining: [there, again]))
        #expect(loop.points.contains { $0.x >= 415 })
    }

    /// An outline given (a mask's, or one carried to the next drawing)
    /// that goes round a lock is followed out to its tip and back, not
    /// across where its two sides come near.
    @Test(arguments: [8.0, 16, 24])
    func aLoopAlongALockGoesToItsTip(_ off: Double) throws {
        let trace = try lock()
        let out = stride(from: 110.0, through: 420, by: 3).map { CGPoint(x: $0, y: 180 + ($0 - 100) * 0.0625 - off) }
        let round = (0...8).map { k -> CGPoint in
            let angle = -Double.pi / 2 + Double(k) * .pi / 8
            return CGPoint(x: 420 + off * cos(angle), y: 200 + off * sin(angle))
        }
        let back = stride(from: 420.0, through: 110, by: -3).map { CGPoint(x: $0, y: 220 - ($0 - 100) * 0.0625 + off) }
        let loop = try #require(trace.loop(along: out + round + back, reach: 24))
        #expect(loop.points.contains { $0.x >= 412 })
        #expect(trace.share(of: loop.points.filter { $0.x > 130 }) > 0.95)
    }

    /// A click snaps to the line nearest it; past the frame, to its edge.
    @Test func aClickIsFixedOnTheNearestLine() throws {
        let trace = try lock()
        let on = trace.fixed(near: CGPoint(x: 250, y: 178), reach: 24)
        #expect(abs(on.y - (180 + (on.x - 100) * 0.0625)) <= 3)
        let past = trace.fixed(near: CGPoint(x: 300, y: -40), reach: 24)
        #expect(past == CGPoint(x: 300, y: 0))
        let nowhere = trace.fixed(near: CGPoint(x: 300, y: 100), reach: 24)
        #expect(nowhere == CGPoint(x: 300, y: 100))
    }

    /// The line from a fixed point to the pointer, as it moves on, is the
    /// one found for the whole way at once, and back over it is redrawn.
    @Test func theLineFromAPointFollowsThePointer() throws {
        let trace = try lock()
        let start = trace.fixed(near: CGPoint(x: 120, y: 176), reach: 24)
        let out = stride(from: 123.0, through: 400, by: 3).map { CGPoint(x: $0, y: 175 + ($0 - 100) * 0.0625) }
        var following = InkTrace.Following(reach: 24)
        var found: [SIMD2<Int32>]?
        for count in stride(from: 1, through: out.count, by: 5) { found = trace.way(from: start, by: Array(out.prefix(count)), continuing: &following) }
        found = trace.way(from: start, by: out, continuing: &following)
        var whole = InkTrace.Following(reach: 24)
        #expect(found == trace.way(from: start, by: out, continuing: &whole))
        let end = try #require(found?.last)
        #expect(abs(Double(end.x) - 400) <= 3)
        // Back to 300: the line ends there, not at 400 and back.
        let back = stride(from: 397.0, through: 300, by: -3).map { CGPoint(x: $0, y: 179 + ($0 - 100) * 0.0625) }
        let redrawn = try #require(trace.way(from: start, by: out + back, continuing: &following))
        #expect(redrawn.allSatisfy { $0.x <= 315 })
    }

    private static func pixel(_ point: CGPoint) -> SIMD2<Int32> { SIMD2(Int32(point.x), Int32(point.y)) }

    // MARK: The brush

    /// Along a line alone the brush keeps its size; beside another, it is
    /// no wider than the gap, so the other can't be reached.
    @Test func theBrushNarrowsBesideAnotherLine() throws {
        let alone = try drawn { context in
            context.addLines(between: [CGPoint(x: 20, y: 150), CGPoint(x: 620, y: 150)])
            context.strokePath()
        }
        let along = CGVector(dx: 1, dy: 0)
        #expect(alone.reach(at: CGPoint(x: 300, y: 154), heading: along, most: 30) == 30)
        let beside = try drawn { context in
            context.addLines(between: [CGPoint(x: 20, y: 150), CGPoint(x: 620, y: 150)])
            context.addLines(between: [CGPoint(x: 20, y: 162), CGPoint(x: 620, y: 162)])
            context.strokePath()
        }
        let narrow = beside.reach(at: CGPoint(x: 300, y: 146), heading: along, most: 30)
        #expect(narrow < 12)
        #expect(narrow >= InkTrace.leastReach)
    }

    /// Coming to a corner the brush narrows to it; going away from one, it
    /// doesn't.
    @Test func theBrushNarrowsComingToACorner() throws {
        let corner = try drawn { context in
            context.addLines(between: [CGPoint(x: 100, y: 150), CGPoint(x: 400, y: 150), CGPoint(x: 400, y: 340)])
            context.strokePath()
        }
        let coming = corner.reach(at: CGPoint(x: 385, y: 148), heading: CGVector(dx: 1, dy: 0), most: 40)
        #expect(coming < 20)
        let going = corner.reach(at: CGPoint(x: 385, y: 148), heading: CGVector(dx: -1, dy: 0), most: 40)
        #expect(going == 40)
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
