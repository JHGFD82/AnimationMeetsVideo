import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A path's points lined up, spaced, rounded, cut and joined
/// (docs/shape-designer.md, "Points").
@Suite struct PathEditingTests {
    private func points(_ places: [(Double, Double)], closed: Bool = false) -> FreePath {
        FreePath(vertices: places.map { FreePath.Vertex(CGPoint(x: $0.0, y: $0.1)) }, closed: closed)
    }

    private func places(_ path: FreePath) -> [CGPoint] { path.vertices.map(\.point) }

    private func effect(_ path: FreePath) -> Effect {
        var effect = Effect(kind: .path)
        effect.changeControl(.path) { $0.setPath(path, at: .zero) }
        return effect
    }

    @Test func pointsLineUpWithTheFarthest() {
        var path = points([(0, 0), (10, 40), (30, 90)])
        path.align([0, 1], .right)
        #expect(places(path).map(\.x) == [10, 10, 30])
        path.align([0, 1, 2], .middle)
        #expect(places(path).map(\.y) == [45, 45, 45])
        path.align([], .top)
        #expect(places(path).map(\.x) == [10, 10, 30])
    }

    @Test func pointsAreSpacedBetweenTheTwoFarthest() {
        var path = points([(0, 0), (90, 5), (10, 7), (100, 9)])
        path.space([0, 1, 2, 3], across: true)
        // In the order they are across, not along the path.
        #expect(places(path).map { $0.x.rounded() } == [0, 67, 33, 100])
        #expect(places(path).map(\.y) == [0, 5, 7, 9])
        // Two have nothing between them.
        path.space([0, 3], across: false)
        #expect(places(path).map(\.y) == [0, 5, 7, 9])
    }

    @Test func aRightAngleRoundsToAnArc() {
        var square = points([(0, 0), (100, 0), (100, 100), (0, 100)], closed: true)
        #expect(square.isRoundable(0))
        square.roundCorners([1], radius: 20)
        #expect(places(square) == [CGPoint(x: 0, y: 0), CGPoint(x: 80, y: 0), CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)])
        // The tangents of a quarter circle.
        let handle = 20 * 0.5523
        #expect(abs(square.vertices[1].outTangent.dx - handle) < 0.01 && square.vertices[1].outTangent.dy == 0)
        #expect(abs(square.vertices[2].inTangent.dy + handle) < 0.01)
        // As far as half the side, however much is asked.
        var round = points([(0, 0), (100, 0), (100, 100), (0, 100)], closed: true)
        round.roundCorners([0, 1, 2, 3], radius: 500)
        #expect(round.vertices.count == 8)
        let area = round.cgPath().boundingBoxOfPath
        #expect(abs(area.width - 100) < 0.01 && abs(area.height - 100) < 0.01)
    }

    /// Every keyframe ends with as many points, a corner to round there or
    /// not.
    @Test func roundingKeepsAsManyPointsWhereThereIsNoCorner() {
        var open = points([(0, 0), (50, 0), (50, 50)])
        #expect(!open.isRoundable(0) && open.isRoundable(1) && !open.isRoundable(2))
        let before = open.cgPath()
        open.roundCorners([0], radius: 10)
        #expect(open.vertices.count == 4 && open.cgPath().boundingBoxOfPath == before.boundingBoxOfPath)
    }

    @Test func aClosedPathOpensWhereItIsCut() throws {
        let square = effect(points([(0, 0), (100, 0), (100, 100), (0, 100)], closed: true))
        var stack = [square]
        let made = stack.cutPath(square.id, at: 2)
        #expect(made == nil && stack.count == 1)
        let path = try #require(stack[0].control(.path)).freePath(at: .zero)
        #expect(!path.closed)
        #expect(places(path) == [CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100), CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)])
    }

    @Test func anOpenPathIsCutInTwoAndJoinedAgain() throws {
        let line = effect(points([(0, 0), (50, 0), (100, 0), (100, 50)]))
        var stack = [line]
        // Its ends have nothing on one side.
        #expect(stack.cutPath(line.id, at: 0) == nil && stack.count == 1)
        let made = stack.cutPath(line.id, at: 1)
        let second = try #require(made)
        #expect(stack.map(\.id) == [line.id, second])
        let halves = stack.compactMap { $0.control(.path)?.freePath(at: .zero).vertices.count }
        #expect(halves == [2, 3])

        #expect(stack.whyNotJoined([line.id]) != nil)
        #expect(stack.whyNotJoined([line.id, second]) == nil)
        let joined = stack.joinPaths([line.id, second], at: .zero)
        #expect(joined == line.id && stack.count == 1)
        let path = try #require(stack[0].control(.path)).freePath(at: .zero)
        #expect(places(path) == [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 50)])
    }

    /// Whichever ends are nearest, turned round if need be; and where both
    /// pairs meet, closed.
    @Test func pathsJoinAtTheirNearestEnds() throws {
        let a = points([(0, 0), (100, 0)]), b = points([(0, 100), (100, 10)])
        let joined = try #require(a.joined(to: b, reach: 1))
        #expect(places(joined) == [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 10), CGPoint(x: 0, y: 100)])
        #expect(!joined.closed)
        let closes = points([(100, 0), (50, 80), (0, 0)])
        let whole = try #require(a.joined(to: closes, reach: 1))
        #expect(whole.closed && whole.vertices.count == 3)
        #expect(points([(0, 0), (1, 1), (2, 0)], closed: true).joined(to: a, reach: 1) == nil)
    }

    @Test func anAnimatedPathIsCutAtEveryKeyframe() throws {
        var line = effect(points([(0, 0), (50, 0), (100, 0)]))
        line.changeControl(.path) {
            $0.number.setAnimated(true, at: .zero)
            $0.setPath(points([(0, 0), (50, 40), (100, 0)]), at: CMTime(value: 1, timescale: 1))
        }
        var stack = [line]
        stack.cutPath(line.id, at: 1)
        #expect(stack.count == 2)
        for effect in stack {
            let control = try #require(effect.control(.path))
            #expect(control.number.keyframes.count == 2)
            #expect(control.freePath(at: .zero).vertices.count == 2)
            #expect(control.freePath(at: CMTime(value: 1, timescale: 1)).vertices.contains { $0.point == CGPoint(x: 50, y: 40) })
        }
        #expect(stack.whyNotJoined(Set(stack.map(\.id))) != nil)
    }
}
