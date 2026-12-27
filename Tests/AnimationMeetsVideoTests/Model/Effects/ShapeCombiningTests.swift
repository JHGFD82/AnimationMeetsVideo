import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Shapes joined in one outline (docs/shape-designer.md, "Combining").
@Suite struct ShapeCombiningTests {
    private let center = CGPoint(x: 500, y: 500)

    /// A square `side` across, its middle `x` from the frame's.
    private func square(_ side: Double = 100, at x: Double = 0, _ combining: ShapeCombining = .separate, kind: EffectKind = .rectangle) -> Effect {
        var effect = Effect(kind: kind)
        effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [side, side])) }
        effect.changeControl(.shapePosition) { $0.number = AnimatedValue(ComponentValue(values: [x, 0])) }
        effect.combining = combining
        return effect
    }

    private func shapes(_ effects: [Effect]) -> [ShapeStep] {
        StackFolding.steps(effects: effects, anchorPoint: AnimatedValue(.zero), at: .zero, center: center).compactMap {
            if case .shape(let shape) = $0 { shape } else { nil }
        }
    }

    private func isIn(_ path: CGPath, _ x: Double) -> Bool { path.contains(CGPoint(x: center.x + x, y: center.y)) }

    @Test func aNewShapeDrawsOnItsOwn() {
        #expect(Effect(kind: .star).combining == .separate)
        #expect(shapes([square(), square(at: 50)]).count == 2)
    }

    /// Two squares 100 across, the front one 50 to the right: at −25 only
    /// the back one, at 25 both, at 75 only the front one.
    @Test(arguments: [
        (ShapeCombining.unite, [true, true, true]), (.subtract, [true, false, false]),
        (.intersect, [false, true, false]), (.exclude, [true, false, true]),
    ])
    func twoAreDrawnAsOne(_ combining: ShapeCombining, _ filled: [Bool]) throws {
        let drawn = shapes([square(), square(at: 50, combining)])
        #expect(drawn.count == 1)
        let path = try #require(drawn.first).path
        #expect([-25, 25, 75].map { isIn(path, $0) } == filled)
    }

    /// Worked out once and drawn like any path from then on, whichever frame
    /// and whatever they are painted with; not once one of them changes.
    @Test func anOutlineIsWorkedOutOnce() throws {
        let back = square(101), front = square(at: 53, .subtract)
        var red = back
        red.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [1, 0, 0, 1])) }
        let first = try #require(shapes([back, front]).first).path
        #expect(try #require(shapes([red, front]).first).path === first)
        let moved = try #require(shapes([back, square(at: 60, .subtract)]).first).path
        #expect(moved !== first)
        #expect(!isIn(first, 5) && isIn(moved, 5))
    }

    /// Text joins the shapes as the outline of its letters, and stays text;
    /// what animates it neither parts them nor is left behind.
    @Test func textCombinesByItsLetters() throws {
        var text = Effect(kind: .text)
        text.text = TextContent(string: "I", fontName: "Helvetica-Bold")
        text.changeControl(.fontSize) { $0.number = AnimatedValue(ComponentValue(values: [80])) }
        text.combining = .subtract
        let back = square(200), motion = Effect(kind: .textBehavior), front = square(40, at: 80, .subtract)
        var stack = [back, text, motion, front]
        #expect(stack.shapeRuns.map(\.own) == [[0, 1, 3]])
        let drawn = shapes(stack)
        #expect(drawn.count == 1)
        let path = try #require(drawn.first).path
        #expect([-60, 0, 80].map { isIn(path, $0) } == [true, false, false])

        stack.arrangeShapes([text.id], .toFront)
        #expect(stack.map(\.id) == [back.id, front.id, text.id, motion.id])
        stack.separateShapes([text.id])
        #expect(stack.map(\.id) == [back.id, front.id, text.id, motion.id])
        #expect(stack[2].combining == .separate && stack[2].text?.string == "I")
        stack.arrangeShapes([text.id], .toBack)
        #expect(stack.map(\.id) == [text.id, motion.id, back.id, front.id])
        // Merged, it is its letters' outlines.
        stack.combineShapes([text.id, back.id, front.id], by: .unite)
        #expect(stack.mergeShapes([text.id], at: .zero).count > 0)
        #expect(!stack.isEmpty && stack.allSatisfy { $0.kind == .path })
    }

    @Test func theFirstPaintsThemAll() throws {
        var back = square(), front = square(at: 50, .unite)
        back.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [1, 0, 0, 1])) }
        front.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [0, 0, 1, 1])) }
        #expect(try #require(shapes([back, front]).first).fill == [1, 0, 0, 1])
        #expect([back, front].isPainted(byAnother: front))
        #expect(![back, front].isPainted(byAnother: back))
    }

    @Test func eachJoinsWhatThoseBeforeItMade() throws {
        // United, then the middle cut out of both.
        let path = try #require(shapes([square(), square(at: 100, .unite), square(40, at: 50, .subtract)]).first).path
        #expect([-25, 50, 125].map { isIn(path, $0) } == [true, false, true])
    }

    @Test func aTransformBetweenThemKeepsThemApart() {
        #expect(shapes([square(), Effect(kind: .transform), square(at: 50, .subtract)]).count == 2)
        var off = Effect(kind: .transform)
        off.enabled = false
        #expect(shapes([square(), off, square(at: 50, .subtract)]).count == 1)
    }

    /// Turning off the shape at the back must not make the others cut the
    /// one above it.
    @Test func aHiddenShapeKeepsItsPlace() throws {
        var hidden = square(at: 300)
        hidden.enabled = false
        let drawn = shapes([square(), hidden, square(at: 10, .subtract)])
        #expect(drawn.count == 2)
        #expect(isIn(try #require(drawn.first).path, 0))
    }

    @Test func aShapeWithNoSizeLeavesTheRestAsTheyAre() throws {
        let cut = try #require(shapes([square(), square(0, at: 0, .subtract)]).first)
        #expect(isIn(cut.path, 0))
        // Growing from nothing, the first still paints what joins it.
        let grown = try #require(shapes([square(0), square(at: 50, .unite)]).first)
        #expect(isIn(grown.path, 50))
        // What is cut away whole paints nothing.
        #expect(try #require(shapes([square(), square(200, at: 0, .subtract)]).first).paints.isEmpty)
    }

    @Test func anOpenPathStaysOnItsOwn() {
        var path = Effect(kind: .path)
        path.changeControl(.path) {
            $0.setPath(FreePath(vertices: [.init(.zero), .init(CGPoint(x: 50, y: 0)), .init(CGPoint(x: 50, y: 50))]), at: .zero)
        }
        path.combining = .subtract
        #expect(path.combining == .separate)
        path.changeControl(.path) { $0.closed = true }
        #expect(path.combining == .subtract)
    }

    @Test func theRenderKeySaysHowTheyJoin() throws {
        let keys = ShapeCombining.joining.compactMap { shapes([square(), square(at: 50, $0)]).first?.keyText }
        #expect(Set(keys).count == 4)
    }

    @Test func theClipsBoxIsRoundWhatIsDrawn() throws {
        let box = try #require(TransformHandles.shapesRect([square(), square(at: 80, .subtract)], at: .zero, center: center))
        #expect(abs(box.minX - 450) < 0.01 && abs(box.maxX - 530) < 0.01)
    }

    // MARK: The pathfinder

    @Test func combiningBringsTheShapesTogether() throws {
        let back = square(), other = square(at: 300), front = square(at: 50)
        var stack = [back, other, front]
        stack.combineShapes([back.id, front.id], by: .subtract)
        #expect(stack.map(\.id) == [back.id, front.id, other.id])
        #expect(stack.map(\.combining) == [.separate, .subtract, .separate])
        // Another way for the same two only changes how they join.
        stack.combineShapes([back.id, front.id], by: .unite)
        #expect(stack.map(\.combining) == [.separate, .unite, .separate])
    }

    @Test func separatingOneKeepsTheRestJoined() throws {
        let back = square(), first = square(at: 50, .subtract), second = square(at: -50, .subtract)
        var stack = [back, first, second]
        stack.separateShapes([first.id])
        #expect(stack.map(\.id) == [back.id, second.id, first.id])
        #expect(stack.map(\.combining) == [.separate, .subtract, .separate])
        stack.separateShapes([back.id])
        #expect(stack.allSatisfy { $0.combining == .separate })
    }

    @Test func whatCantBeCombinedSaysWhy() {
        let back = square(), front = square(at: 50)
        #expect([back, front].whyNotCombined([back.id]) != nil)
        #expect([back, front].whyNotCombined([back.id, front.id]) == nil)
        let transform = Effect(kind: .transform)
        #expect([back, transform, front].whyNotCombined([back.id, front.id])?.contains("Transform") == true)
        // The front one brings its own along only when all are picked.
        let joined = square(at: 60, .unite)
        #expect([back, Effect(kind: .ellipse), front, joined].whyNotCombined([back.id, front.id]) != nil)
        #expect([back, front, joined].whyNotCombined([back.id, front.id, joined.id]) == nil)
    }

    /// A small square cut out of a big one is two outlines, which still
    /// draw a hole.
    @Test func mergingKeepsHoles() throws {
        let back = square(100, at: 20), hole = square(40, at: 20, .subtract)
        var stack = [back, hole]
        let before = try #require(shapes(stack).first).path
        #expect(stack.mergeShapes([hole.id], at: .zero).count == 1)
        #expect(stack.map(\.kind) == [.path, .path])
        #expect(stack.map(\.combining) == [.separate, .exclude])
        let drawn = shapes(stack)
        #expect(drawn.count == 1)
        let after = try #require(drawn.first).path
        for x in [-25.0, -20, 0, 20, 35, 60, 75] { #expect(isIn(after, x) == isIn(before, x), "\(x)") }
        // It turns about the same place.
        #expect(stack[0].control(.shapePosition)?.values(at: .zero) == [20, 0])
    }

    @Test func dividingMakesAPathOfEachPart() throws {
        var back = square(), front = square(at: 50)
        back.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [1, 0, 0, 1])) }
        front.changeControl(.fill) { $0.number = AnimatedValue(ComponentValue(values: [0, 0, 1, 1])) }
        var stack = [back, front]
        #expect(stack.divideShapes([back.id, front.id], at: .zero).count == 3)
        let drawn = shapes(stack)
        #expect(drawn.count == 3)
        func fill(at x: Double) -> [Double]? {
            let there = drawn.filter { isIn($0.path, x) }
            return there.count == 1 ? there[0].fill : nil
        }
        #expect(fill(at: -25) == [1, 0, 0, 1])
        #expect(fill(at: 25) == [0, 0, 1, 1])
        #expect(fill(at: 75) == [0, 0, 1, 1])
    }
}
