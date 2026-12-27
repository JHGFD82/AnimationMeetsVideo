import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A clip's shapes as the Shape Designer picks, orders and converts them.
@Suite struct DesignedShapesTests {
    private func square(_ side: Double, at x: Double, kind: EffectKind = .rectangle) -> Effect {
        var effect = Effect(kind: kind)
        effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [side, side])) }
        effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [x, 0])) }
        return effect
    }

    /// A graphic clip with `effects`, and what the viewer knows of it.
    private func context(_ effects: [Effect]) throws -> HandleContext {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let added = project.addShapeLayer(.rectangle, to: main)
        let id = try #require(added).clipID
        project.editClip(id, in: main) { $0.effects = effects }
        let clip = try #require(project.clipAndLayer(id, in: main)?.clip)
        let size = CGSize(width: 1000, height: 1000)
        return HandleContext(clip: clip, sourceTime: .zero, frameSize: size, pictureRect: CGRect(origin: .zero, size: size))
    }

    private func hit(_ x: Double, _ context: HandleContext) -> UUID? {
        context.clip.effects.shape(at: CGPoint(x: 500 + x, y: 500), reach: 4, context)
    }

    @Test func theShapeInFrontIsHit() throws {
        let back = square(100, at: 0), front = square(100, at: 50)
        var hidden = square(100, at: 0)
        hidden.enabled = false
        let context = try context([back, front, hidden])
        #expect(hit(-25, context) == back.id)
        #expect(hit(25, context) == front.id)
        #expect(hit(102, context) == front.id)
        #expect(hit(200, context) == nil)
    }

    /// Inside an open path there is nothing; on its line there is.
    @Test func anOpenPathIsHitOnItsLine() throws {
        var path = Effect(kind: .path)
        path.changeControl(.path) {
            $0.setPath(FreePath(vertices: [-100, 0, 100].map { FreePath.Vertex(CGPoint(x: $0, y: $0 == 0 ? -100 : 0)) }), at: .zero)
        }
        let context = try context([path])
        #expect(context.clip.effects.shape(at: CGPoint(x: 500, y: 450), reach: 4, context) == nil)
        #expect(context.clip.effects.shape(at: CGPoint(x: 500, y: 401), reach: 4, context) == path.id)
    }

    /// Behind a Transform the outline is where the picture is moved to.
    @Test func aMovedShapeIsHitWhereItShows() throws {
        var transform = Effect(kind: .transform)
        transform.changeControl(.position) { $0.number = AnimatedValue(ComponentValue(values: [200, 0])) }
        let shape = square(100, at: 0)
        let context = try context([shape, transform])
        #expect(hit(200, context) == shape.id)
        #expect(hit(0, context) == nil)
    }

    @Test func shapesMovePastEachOther() {
        let a = square(10, at: 0), blur = Effect(kind: .transform), b = square(10, at: 0), c = square(10, at: 0)
        var stack = [a, blur, b, c]
        stack.arrangeShapes([a.id], .forward)
        #expect(stack.map(\.id) == [blur.id, b.id, a.id, c.id])
        #expect(!stack.canArrangeShapes([c.id], .forward) && stack.canArrangeShapes([c.id], .toBack))
        stack.arrangeShapes([c.id], .forward)
        #expect(stack.map(\.id) == [blur.id, b.id, a.id, c.id])
        stack.arrangeShapes([a.id], .backward)
        #expect(stack.map(\.id) == [blur.id, a.id, b.id, c.id])
        stack.arrangeShapes([a.id], .toFront)
        #expect(stack.map(\.id) == [blur.id, b.id, c.id, a.id])
        stack.arrangeShapes([a.id], .toBack)
        #expect(stack.map(\.id) == [blur.id, a.id, b.id, c.id])
    }

    /// Several picked go together, whether dragged between two others or
    /// brought forward, and keep the order they have.
    @Test func shapesMoveTogether() {
        let shapes = (0..<5).map { _ in square(10, at: 0) }, ids = shapes.map(\.id)
        func moved(_ change: (inout [Effect]) -> Void) -> [Int] {
            var stack = shapes
            change(&stack)
            return stack.compactMap { ids.firstIndex(of: $0.id) }
        }
        #expect(moved { $0.moveShapes([ids[0], ids[2]], toGap: 4) } == [1, 3, 0, 2, 4])
        #expect(moved { $0.moveShapes([ids[4], ids[2]], toGap: 1) } == [0, 2, 4, 1, 3])
        #expect(moved { $0.moveShapes([ids[2]], toGap: 5) } == [0, 1, 3, 4, 2])
        // Let go where they are, or with nothing to go between.
        #expect(moved { $0.moveShapes([ids[2]], toGap: 2) } == [0, 1, 2, 3, 4])
        #expect(moved { $0.moveShapes([ids[2]], toGap: 3) } == [0, 1, 2, 3, 4])
        #expect(moved { $0.moveShapes(Set(ids), toGap: 0) } == [0, 1, 2, 3, 4])
        #expect(moved { $0.arrangeShapes([ids[0], ids[1]], .forward) } == [2, 0, 1, 3, 4])
        #expect(moved { $0.arrangeShapes([ids[1], ids[4]], .forward) } == [0, 2, 3, 1, 4])
        #expect(moved { $0.arrangeShapes([ids[3], ids[4]], .backward) } == [0, 1, 3, 4, 2])
        #expect(moved { $0.arrangeShapes([ids[0], ids[4]], .toBack) } == [0, 4, 1, 2, 3])
    }

    @Test func aShapeBecomesAPathInItsPlace() throws {
        let a = square(100, at: 0), b = square(100, at: 20)
        var stack = [a, b]
        let made = stack.convertShapeToPath(a.id, at: .zero)
        let path = try #require(stack.first)
        #expect(path.id == made && path.kind == .path)
        #expect(path.control(.path)?.freePath(at: .zero).vertices.count == 4)
        #expect(stack.last?.id == b.id)
        var none = [square(0, at: 0)]
        let refused = none.convertShapeToPath(none[0].id, at: .zero)
        #expect(refused == nil)
    }

    /// It opens on the shape picked, or else on the one in front.
    @Test func itOpensOnTheShapeInFront() throws {
        let a = square(10, at: 0), b = square(10, at: 0)
        let clip = try context([a, b, Effect(kind: .transform)]).clip
        #expect(EffectDesignerKind.shape.effect(in: clip) == b.id)
        #expect(EffectDesignerKind.shape.effect(in: clip, picked: a.id) == a.id)
        #expect(EffectDesignerKind.shape.effect(in: try context([Effect(kind: .transform)]).clip) == nil)
    }
}
