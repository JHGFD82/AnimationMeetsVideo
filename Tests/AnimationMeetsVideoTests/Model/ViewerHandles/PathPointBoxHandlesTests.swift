import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The box round points picked together, and the rectangle that picks them
/// (docs/shape-designer.md, "Points").
@Suite struct PathPointBoxHandlesTests {
    private let frame = CGSize(width: 1000, height: 1000)
    private typealias Part = PathPointBoxHandles.Part

    /// A square of a hundred pixels from the frame's middle, on a Path.
    private func square(_ position: CGPoint = .zero) -> Effect {
        var effect = Effect(kind: .path)
        effect.changeControl(.path) {
            $0.setPath(FreePath(vertices: [(0, 0), (100, 0), (100, 100), (0, 100)].map { .init(CGPoint(x: $0.0, y: $0.1)) }, closed: true), at: .zero)
        }
        effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [Double(position.x), Double(position.y)])) }
        return effect
    }

    private func context(_ effect: Effect, picked: Set<Int>) -> HandleContext {
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        clip.effects = [effect]
        return HandleContext(
            clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame), selectedEffectID: effect.id,
            picked: picked.min().map { PathHandles.Part.vertex($0).handle }, pickedPoints: picked
        )
    }

    private func dragged(_ part: Part, by delta: CGVector, shift: Bool = false, option: Bool = false, fine: Bool = false, _ effect: Effect, _ picked: Set<Int>) throws -> [CGPoint] {
        let context = self.context(effect, picked: picked), set = PathPointBoxHandles(effectID: effect.id)
        let handle = try #require(set.handles(context).first { $0.id == part.handle })
        var drag = HandleDrag(handle: handle.id, start: handle.place, shift: shift)
        drag.fine = fine
        drag.hold(option: option, for: set.optionUse(of: handle.id, context))
        drag.move(
            to: CGPoint(x: handle.place.x + delta.dx, y: handle.place.y + delta.dy), about: set.pivot(of: handle.id, context), holdingWithin: 1
        )
        let edited = try #require(set.edit(drag, context)).applied(to: context.clip)
        return try #require(edited.effect(id: effect.id)?.control(.path)).freePath(at: .zero).vertices.map(\.point)
    }

    @Test func theBoxShowsForPointsPickedTogether() {
        let path = square(), set = PathPointBoxHandles(effectID: path.id)
        #expect(set.handles(context(path, picked: [])).isEmpty)
        #expect(set.handles(context(path, picked: [1])).isEmpty)
        let handles = set.handles(context(path, picked: [0, 2]))
        #expect(handles.count == 5)
        #expect(handles[0].place == CGPoint(x: 488, y: 488) && handles[2].place == CGPoint(x: 612, y: 612))
        for handle in handles { #expect(Part(handle.id)?.handle == handle.id) }
    }

    @Test func aCornerScalesThePickedPointsFromTheOneAcross() throws {
        let points = try dragged(.corner(.bottomRight), by: CGVector(dx: 100, dy: 50), square(), [0, 1, 2, 3])
        #expect(points == [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 150), CGPoint(x: 0, y: 150)])
        // Alike both ways with Shift, by the farther.
        let even = try dragged(.corner(.topLeft), by: CGVector(dx: -100, dy: 0), shift: true, square(), [0, 1, 2, 3])
        #expect(even == [CGPoint(x: -100, y: -100), CGPoint(x: 100, y: -100), CGPoint(x: 100, y: 100), CGPoint(x: -100, y: 100)])
        // The points not picked stay.
        let right = try dragged(.corner(.bottomRight), by: CGVector(dx: 0, dy: 100), square(CGPoint(x: 30, y: 0)), [1, 2])
        #expect(right == [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 200), CGPoint(x: 0, y: 100)])
    }

    /// Option scales about the middle, at the pointer's own pace, in the
    /// loupe too.
    @Test(arguments: [false, true]) func withOptionACornerScalesFromTheMiddle(inLoupe: Bool) throws {
        let all: Set<Int> = [0, 1, 2, 3]
        let points = try dragged(.corner(.bottomRight), by: CGVector(dx: 25, dy: 50), option: true, fine: inLoupe, square(), all)
        #expect(points == [CGPoint(x: -25, y: -50), CGPoint(x: 125, y: -50), CGPoint(x: 125, y: 150), CGPoint(x: -25, y: 150)])
        let even = try dragged(.corner(.topLeft), by: CGVector(dx: -50, dy: 0), shift: true, option: true, fine: inLoupe, square(), all)
        #expect(even == [CGPoint(x: -50, y: -50), CGPoint(x: 150, y: -50), CGPoint(x: 150, y: 150), CGPoint(x: -50, y: 150)])
        // Without it the loupe, which slows the pointer itself, slows no
        // more.
        let plain = try dragged(.corner(.bottomRight), by: CGVector(dx: 100, dy: 50), fine: inLoupe, square(), all)
        #expect(plain == [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 150), CGPoint(x: 0, y: 150)])
    }

    /// Only where a size already grows from its center does Option do
    /// nothing; elsewhere it goes finer.
    @Test func optionSlowsNoScale() throws {
        func use(_ kind: EffectKind, _ handle: HandleID) throws -> HandleOption {
            let context = self.context(Effect(kind: kind), picked: [])
            let sets: [any ViewerHandleSet] = [ShapeHandles(effectID: context.selectedEffectID!), DeclaredHandles(effectID: context.selectedEffectID!)]
            let set = try #require(sets.first { $0.handles(context).contains { $0.id == handle } }, "\(kind) \(handle)")
            return set.optionUse(of: handle, context)
        }
        #expect(try use(.rectangle, ShapeHandles.Part.size.handle) == .nothing)
        #expect(try use(.rectangle, ShapeHandles.Part.width.handle) == .nothing)
        #expect(try use(.rectangle, ShapeHandles.Part.center.handle) == .finer)
        // A Box Mask's Width, and its Angle.
        #expect(try use(EffectKind(package: "rectangleMask"), DeclaredHandles.handle(0)) == .nothing)
        #expect(try use(EffectKind(package: "rectangleMask"), DeclaredHandles.handle(2)) == .finer)
    }

    @Test func theHandleOnTopTurnsThem() throws {
        let path = square(), context = self.context(path, picked: [0, 1, 2, 3]), set = PathPointBoxHandles(effectID: path.id)
        let pivot = try #require(set.pivot(of: Part.turn.handle, context))
        #expect(pivot == CGPoint(x: 550, y: 550))
        let handle = try #require(set.handles(context).first { $0.id == Part.turn.handle })
        var drag = HandleDrag(handle: handle.id, start: handle.place, shift: true)
        // A quarter turn to the right, near enough for Shift.
        drag.move(to: CGPoint(x: 630, y: 552), about: pivot, holdingWithin: 1)
        let edited = try #require(set.edit(drag, context)).applied(to: context.clip)
        let points = try #require(edited.effect(id: path.id)?.control(.path)).freePath(at: .zero).vertices.map(\.point)
        #expect(points == [CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100), CGPoint(x: 0, y: 0)])
    }

    @Test func theArrowsSizeAndTurnThem() throws {
        let path = square(), context = self.context(path, picked: [0, 1, 2, 3]), set = PathPointBoxHandles(effectID: path.id)
        #expect(set.keyTargets(context).map(\.name) == ["Size of Picked Points", "Angle of Picked Points"])
        let larger = try #require(set.nudge(Part.corner(.bottomRight).handle, .right, step: .large, context)).applied(to: context.clip)
        let points = try #require(larger.effect(id: path.id)?.control(.path)).freePath(at: .zero).vertices.map(\.point)
        #expect(points == [CGPoint(x: -5, y: -5), CGPoint(x: 105, y: -5), CGPoint(x: 105, y: 105), CGPoint(x: -5, y: 105)])
    }

    @Test func aRectanglePicksThePointsInsideIt() {
        var marquee = PointMarquee(
            effectID: UUID(), places: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100)], start: CGPoint(x: 120, y: 120),
            before: [0], adds: false, picked: .move
        )
        // Dragged back, it is the same rectangle.
        #expect(marquee.points(in: marquee.rect(to: CGPoint(x: 90, y: -10))) == [1, 2])
        #expect(marquee.points(in: marquee.rect(to: CGPoint(x: 110, y: 110))).isEmpty)
        marquee.adds = true
        #expect(marquee.points(in: marquee.rect(to: CGPoint(x: 90, y: 90))) == [0, 2])
    }
}
