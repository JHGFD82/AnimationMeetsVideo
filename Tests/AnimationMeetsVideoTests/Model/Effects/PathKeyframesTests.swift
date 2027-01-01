import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A path whose keyframes have points of their own, and how they blend
/// (docs/mask-path-keyframes.md).
@Suite struct PathKeyframesTests {
    private typealias Vertex = FreePath.Vertex

    private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 6000) }

    private func ellipse(_ count: Int, from start: Double = 0, width: Double = 200, height: Double = 120, at middle: CGPoint = .zero) -> FreePath {
        let step = 2 * Double.pi / Double(count), reach = 4 / 3 * tan(step / 4)
        return FreePath(vertices: (0..<count).map { index in
            let angle = start + Double(index) * step
            let along = CGVector(dx: -sin(angle) * width * reach, dy: cos(angle) * height * reach)
            return Vertex(
                CGPoint(x: middle.x + cos(angle) * width, y: middle.y + sin(angle) * height),
                in: CGVector(dx: -along.dx, dy: -along.dy), out: along
            )
        }, closed: true)
    }

    private func box(_ width: Double, _ height: Double) -> FreePath {
        FreePath(vertices: [
            Vertex(CGPoint(x: -width, y: -height)), Vertex(CGPoint(x: width, y: -height)),
            Vertex(CGPoint(x: width, y: height)), Vertex(CGPoint(x: -width, y: height)),
        ], closed: true)
    }

    private func control(_ paths: [FreePath]) -> EffectControl {
        var control = EffectControl(kind: .path)
        control.number.setAnimated(true, at: .zero)
        for (index, path) in paths.enumerated() { control.setPath(path, at: seconds(Double(index))) }
        return control
    }

    /// How far any part of one outline is from the other, sampled both ways.
    private func apart(_ a: FreePath, _ b: FreePath) -> Double {
        func from(_ one: FreePath, _ other: FreePath) -> Double {
            (0..<one.segmentCount).flatMap { segment in (0...12).map { one.point(onSegment: segment, at: Double($0) / 12) } }
                .map { other.nearest(to: $0)?.distance ?? .infinity }.max() ?? .infinity
        }
        return max(from(a, b), from(b, a))
    }

    // MARK: Blending

    @Test func eachKeyframeShowsWhatWasDrawnThere() {
        let drawn = [ellipse(12), box(90, 60), ellipse(5, from: 0.4), ellipse(31, from: 2)]
        let control = control(drawn)
        for (index, path) in drawn.enumerated() {
            let shown = control.freePath(at: seconds(Double(index)))
            #expect(shown.vertices.count == path.vertices.count)
            #expect(apart(shown, path) < 0.01)
            // Nor does the blend jump as it leaves or gets there.
            for near in [-0.0005, 0.0005] where control.number.keyframes.first!.time.seconds...control.number.keyframes.last!.time.seconds ~= Double(index) + near {
                #expect(apart(control.freePath(at: seconds(Double(index) + near)), path) < 1, "\(index) \(near)")
            }
        }
    }

    @Test func nothingJumpsOverAThousandSteps() throws {
        let control = control([ellipse(12), box(90, 60)])
        let first = control.freePath(at: seconds(0.0005)), last = control.freePath(at: seconds(0.9995))
        try #require(first.vertices.count == last.vertices.count)
        let share = zip(first.vertices, last.vertices).map { ($0.point - $1.point).length }.max()! / 999
        var before = first
        for step in 1..<999 {
            let now = control.freePath(at: seconds(0.0005 + Double(step) / 1000))
            let moved = zip(before.vertices, now.vertices).map { ($0.point - $1.point).length }.max()!
            #expect(moved < share * 1.7 + 0.01)
            before = now
        }
    }

    @Test func counterpartsChangeNoOutline() throws {
        var a = ellipse(9), b = ellipse(4, from: 0.3, width: 260)
        a.nameAll()
        b.nameAll()
        // Three of its points are the first's.
        for (index, other) in [(0, 1), (1, 4), (3, 7)] { b.vertices[index].id = a.vertices[other].id }
        let pair = try #require(PathBlend(a, b))
        #expect(pair.from.vertices.count == 10 && pair.to.vertices.count == 10)
        #expect(pair.from.vertices.map(\.id) == pair.to.vertices.map(\.id))
        #expect(apart(pair.from, a) < 0.01 && apart(pair.to, b) < 0.01)
        #expect(abs(pair.from.signedArea - a.signedArea) < abs(a.signedArea) * 0.001)
        #expect(abs(pair.to.signedArea - b.signedArea) < abs(b.signedArea) * 0.001)
    }

    @Test(arguments: [true, false]) func theSameShapeDrawnAnotherWayStandsStill(reversed: Bool) {
        let shape = [
            CGPoint(x: -100, y: -80), CGPoint(x: 20, y: -110), CGPoint(x: 130, y: -20), CGPoint(x: 60, y: 10), CGPoint(x: 90, y: 100), CGPoint(x: -70, y: 70),
        ].map { Vertex($0) }
        let one = FreePath(vertices: shape, closed: true)
        var again = FreePath(vertices: Array(shape[2...] + shape[..<2]), closed: true)
        if reversed { again = PenTool.reversed(again) }
        var control = control([one])
        control.redrawPath(again, at: seconds(1))
        for step in 0...20 { #expect(apart(control.freePath(at: seconds(Double(step) / 20)), one) < 0.01) }
    }

    @Test func openPathsKeepTheirEnds() {
        let short = FreePath(vertices: [Vertex(.zero), Vertex(CGPoint(x: 100, y: 0))])
        let long = FreePath(vertices: [Vertex(CGPoint(x: 0, y: 50)), Vertex(CGPoint(x: 30, y: 90)), Vertex(CGPoint(x: 70, y: 90)), Vertex(CGPoint(x: 100, y: 50))])
        let half = control([short, long]).freePath(at: seconds(0.5))
        #expect(!half.closed)
        #expect(half.vertices.first?.point == CGPoint(x: 0, y: 25) && half.vertices.last?.point == CGPoint(x: 100, y: 25))
    }

    @Test func asManyPointsBlendByNumberAsBefore() {
        let one = ellipse(6), two = ellipse(6, from: 0.8, width: 300)
        let control = control([one, two])
        #expect(!control.hasOwnPoints)
        for step in 0...10 {
            let t = Double(step) / 10
            let expected = FreePath.blend(one.values, two.values, fraction: t)
            #expect(zip(control.freePath(at: seconds(t)).values, expected).allSatisfy { abs($0 - $1) < 1e-9 })
        }
    }

    // MARK: Points

    @Test func removingAtOneKeyframeLeavesTheOthers() {
        var control = control([ellipse(8), ellipse(8, width: 240), ellipse(8, width: 280)])
        let before = [0.0, 2].map { control.freePath(at: seconds($0)) }
        let done1 = control.removePoints([3, 5], at: seconds(1))
        #expect(done1)
        #expect(control.freePath(at: seconds(1)).vertices.count == 6)
        for (path, time) in zip(before, [0.0, 2]) { #expect(control.freePath(at: seconds(time)).values == path.values) }
        // Between two it makes a keyframe.
        let done2 = control.removePoints([0], at: seconds(1.5))
        #expect(done2)
        #expect(control.number.keyframes.count == 4)
        // From all of them.
        let id = control.freePath(at: .zero).vertices[1].id
        let done3 = control.removePoints([1], at: .zero, everywhere: true)
        #expect(done3)
        #expect(control.number.keyframes.allSatisfy { !($0.value.points?.ids.contains { $0 == id } ?? true) })
        #expect(control.freePath(at: .zero).vertices.count == 7)
    }

    @Test func aKeyframeKeepsTwoPoints() {
        var control = control([box(10, 10), box(20, 20)])
        let before = control
        let done4 = control.removePoints([0, 1, 2], at: .zero)
        #expect(!done4)
        #expect(control == before)
    }

    @Test func addingGivesEveryKeyframeThePointAndChangesNone() throws {
        var control = control([ellipse(8), ellipse(8, width: 240)])
        control.removePoints([2], at: seconds(1))
        let before = [0.0, 1].map { control.freePath(at: seconds($0)) }
        let made1 = control.addPoint(onSegment: 4, at: 0.4, time: seconds(1))
        let at = try #require(made1)
        let after = [0.0, 1].map { control.freePath(at: seconds($0)) }
        let id = try #require(after[1].vertices[at].id)
        #expect(after[0].vertices.contains { $0.id == id })
        for (a, b) in zip(before, after) { #expect(b.vertices.count == a.vertices.count + 1 && apart(a, b) < 0.01) }
    }

    /// Joins go by one list of points for every keyframe.
    @Test func ownPointsAndJoinsKeepApart() {
        var own = control([ellipse(8), box(90, 60)])
        own.join([PatternMeeting(point: 1, instance: PatternInstance(move: 1, across: 0, down: 0))], count: 8)
        #expect(own.joins.isEmpty && own.pointIDs.isEmpty)
        var joined = control([ellipse(8), ellipse(8, width: 240)])
        joined.pointIDs = (0..<8).map { _ in UUID() }
        joined.removePoints([7], at: seconds(1))
        #expect(joined.number.keyframes.allSatisfy { $0.value.values.count == 7 * FreePath.numbersPerVertex && $0.value.points == nil })
        #expect(joined.pointIDs.count == 7)
    }

    @Test func movingAPointMovesItAlone() {
        var control = control([ellipse(8), box(90, 60)])
        let other = control.freePath(at: .zero)
        var path = control.freePath(at: seconds(1))
        path.vertices[2].point.x += 30
        control.setPath(path, at: seconds(1))
        #expect(control.freePath(at: seconds(1)).values == path.values)
        #expect(control.freePath(at: .zero).values == other.values)
    }

    @Test func aTraceMatchedIsHeldAndThenBlends() throws {
        var control = control([ellipse(12)])
        control.number.toggleHold(at: .zero)
        control.redrawPath(ellipse(17, from: 1, width: 210, at: CGPoint(x: 40, y: 0)), at: seconds(1))
        #expect(control.freePath(at: seconds(0.9)).values == control.freePath(at: .zero).values)
        control.number.toggleHold(at: .zero)
        let half = control.freePath(at: seconds(0.5))
        #expect(apart(half, ellipse(16, width: 205, at: CGPoint(x: 20, y: 0))) < 4)
    }

    // MARK: Old projects

    @Test func whereAnOldPathJumpedItHolds() {
        var control = EffectControl(kind: .path)
        control.closed = true
        let turned = PenTool.reversed(ellipse(9)), later = PenTool.reversed(ellipse(9, width: 300))
        let paths = [ellipse(5), turned, later]
        control.number = AnimatedValue(ComponentValue(values: []), keyframes: paths.enumerated().map {
            Keyframe(time: seconds(Double($0)), value: ComponentValue(values: $1.values))
        })
        control.holdJumps(turning: true)
        #expect(control.number.keyframes.map(\.hold) == [true, false, false])
        #expect(control.freePath(at: seconds(0.7)).values == paths[0].values)
        // Turned to go the first's way, and the one after with it: the same
        // picture throughout.
        #expect(control.freePath(at: seconds(1)).signedArea * paths[0].signedArea > 0)
        let half = FreePath(values: FreePath.blend(turned.values, later.values, fraction: 0.5), closed: true)
        #expect(apart(control.freePath(at: seconds(1.5)), half) < 0.01)
        let once = control
        control.holdJumps(turning: true)
        #expect(control == once)
    }

    // MARK: Matches

    @Test func pairingByHandKeepsThePairsMadeBefore() throws {
        var control = control([ellipse(10), ellipse(7, from: 0.2)])
        let time = seconds(1)
        let outline = control.freePath(at: time)
        let made2 = control.pairPoint(2, with: 5, at: time)
        let first = try #require(made2)
        #expect(control.matches(at: time)?.matches[2].point == 5)
        let made3 = control.pairPoint(4, with: 8, at: time, keeping: [first])
        let second = try #require(made3)
        #expect(control.matches(at: time)?.matches[2].point == 5)
        #expect(control.matches(at: time)?.matches[4].point == 8)
        #expect(first != second)
        // One that crosses lets the other go.
        _ = control.pairPoint(3, with: 1, at: time, keeping: [first, second])
        let matches = try #require(control.matches(at: time))
        #expect(matches.matches[3].point == 1)
        #expect(control.freePath(at: time).values == outline.values)
        #expect(control.matches(at: .zero) == nil && control.matches(at: seconds(0.5)) == nil)
    }

    @Test func pairingCarriesOnToTheKeyframesAfter() throws {
        var control = control([ellipse(8), ellipse(8, width: 220), ellipse(8, width: 240)])
        let before = control.matches(at: seconds(2))
        let made4 = control.pairPoint(0, with: 1, at: seconds(1))
        _ = try #require(made4)
        #expect(control.matches(at: seconds(2))?.matches.map(\.point) == before?.matches.map(\.point))
        for keyframe in control.number.keyframes {
            let ids = try #require(keyframe.value.points?.ids)
            #expect(Set(ids).count == ids.count)
        }
    }

    @Test func aMatchIsFoundUnderThePointer() throws {
        let matches = try #require(control([box(100, 100), box(50, 50)]).matches(at: seconds(1)))
        func view(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / 2 + 300, y: point.y / 2 + 200) }
        #expect(matches.match(at: CGPoint(x: 352, y: 151), reach: 7, toView: view) == 1)
        #expect(matches.match(at: CGPoint(x: 325, y: 175), reach: 7, toView: view) == nil)
        #expect(matches.pointBefore(at: CGPoint(x: 340, y: 262), reach: 21, toView: view) == 2)
        // The keys go round a closed one.
        #expect(matches.neighbor(of: 3, by: 1) == 0 && matches.neighbor(of: 0, by: -1) == 3)
    }

    // MARK: Position, Scale and Rotation

    @Test func theDesignerCanDriveTheWholeMask() {
        let kinds = EditingProject.designableControls(of: Effect(kind: .pathMask)).map(\.kind)
        #expect(MaskPlacement.controls.allSatisfy(kinds.contains))
        #expect(!kinds.contains(.path))
        #expect(EffectControl(kind: .maskScale).linked)
    }

    private func mask(_ path: FreePath, _ position: [Double] = [0, 0], _ scale: [Double] = [100, 100], _ rotation: Double = 0) -> Effect {
        var effect = Effect(kind: .pathMask)
        effect.changeControl(.path) { $0.setPath(path, at: .zero) }
        effect.changeControl(.maskPosition) { $0.number.value = ComponentValue(values: position) }
        effect.changeControl(.maskScale) { $0.number.value = ComponentValue(values: scale) }
        effect.changeControl(.maskRotation) { $0.number.value = ComponentValue(values: [rotation]) }
        return effect
    }

    @Test func theWholeMaskGoesAboutTheMiddleOfItsPath() throws {
        var path = box(50, 20)
        for index in path.vertices.indices { path.vertices[index].point.x += 200 }
        let placed = try #require(mask(path, [10, 5], [200, 100], 90).placedMaskPath(at: .zero))
        let bounds = placed.cgPath().boundingBoxOfPath
        #expect(abs(bounds.midX - 210) < 1e-9 && abs(bounds.midY - 5) < 1e-9)
        #expect(abs(bounds.width - 40) < 1e-9 && abs(bounds.height - 200) < 1e-9)
        #expect(mask(path).placedMaskPath(at: .zero) == path)
    }

    @Test func aPointMovedOnATurnedMaskStaysWhereItWasPut() throws {
        var effect = mask(ellipse(7), [30, -10], [150, 80], 25)
        let placement = effect.maskPlacement(at: .zero)
        let path = try #require(effect.control(.path)).freePath(at: .zero)
        var moved = path
        moved.vertices[0].point.x += 90
        // Where it is shown as it is dragged.
        let wanted = moved.applying(placement.transform(about: path.middle))
        effect.changeControl(.path) { $0.setPath(moved, at: .zero) }
        effect.settlePath(from: path.middle, at: .zero)
        let shown = try #require(effect.placedMaskPath(at: .zero))
        for (a, b) in zip(shown.vertices, wanted.vertices) { #expect((a.point - b.point).length < 1e-6) }
        // And a trace over it.
        let traced = ellipse(5, width: 90, at: CGPoint(x: 77, y: 12))
        let back = placement.placing(try #require(placement.unplacing(traced)))
        for (a, b) in zip(back.vertices, traced.vertices) { #expect((a.point - b.point).length < 1e-6) }
        #expect(MaskPlacement(scale: .zero).unplacing(traced) == nil)
    }
}
