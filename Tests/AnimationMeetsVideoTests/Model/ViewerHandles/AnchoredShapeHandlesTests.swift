import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Box Mask's and Ellipse Mask's anchor: moved with the mask kept still,
/// and what the mask is sized and turned about.
@Suite struct AnchoredShapeHandlesTests {
    private let frame = CGSize(width: 1920, height: 1080)

    private func control(_ name: String, _ id: String = "rectangleMask") -> ControlKind { ControlKind(package: id, control: name) }

    private func mask(_ id: String = "rectangleMask", _ values: [String: [Double]] = [:]) -> Effect {
        var effect = Effect(kind: EffectKind(package: id))
        for (name, numbers) in values.merging(["maskSize": [400, 200]], uniquingKeysWith: { given, _ in given }) {
            effect.changeControl(control(name, id)) { $0.number = AnimatedValue(ComponentValue(values: numbers)) }
        }
        return effect
    }

    private func context(_ effects: [Effect], _ selected: Effect, at time: CMTime = .zero) -> HandleContext {
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        clip.effects = effects
        return HandleContext(clip: clip, sourceTime: time, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame), selectedEffectID: selected.id)
    }

    private func numbers(_ effect: Effect?, _ name: String, at time: CMTime = .zero) -> [Double] {
        effect?.control(ControlKind(package: effect?.kind.rawValue ?? "", control: name))?.values(at: time) ?? []
    }

    private func close(_ a: [Double], _ b: [Double], within tolerance: Double = 0.001) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// The mask's outline on screen, as its guide draws it.
    private func outline(_ effect: Effect, below: [Effect] = [], at time: CMTime = .zero) -> [Double] {
        let points = DeclaredHandles(effectID: effect.id).outlines(context([effect] + below, effect, at: time)).first?.points ?? []
        return points.flatMap { [Double($0.x), Double($0.y)] }
    }

    private func dragged(
        _ handle: HandleID, by delta: CGVector, _ effect: Effect, below: [Effect] = [], at time: CMTime = .zero, shift: Bool = false, option: Bool = false
    ) -> Effect? {
        let ctx = context([effect] + below, effect, at: time)
        var drag = HandleDrag(handle: handle, start: .zero, shift: shift, option: option)
        drag.move(to: CGPoint(x: delta.dx, y: delta.dy), about: nil, holdingWithin: 10)
        return AnchoredShapeHandles(effectID: effect.id).edit(drag, ctx)?.applied(to: ctx.clip).effect(id: effect.id)
    }

    private func declared(_ name: String, by delta: CGVector, _ effect: Effect) throws -> Effect {
        let ctx = context([effect], effect), set = DeclaredHandles(effectID: effect.id)
        let handle = try #require(set.handles(ctx).first { $0.name == name })
        var drag = HandleDrag(handle: handle.id, start: handle.place)
        drag.move(to: CGPoint(x: handle.place.x + delta.dx, y: handle.place.y + delta.dy), about: nil, holdingWithin: 10)
        return try #require(set.edit(drag, ctx)?.applied(to: ctx.clip).effect(id: effect.id))
    }

    @Test(arguments: ["rectangleMask", "ellipseMask"])
    func theCrosshairIsTheAnchorAndTheInsideMoves(id: String) {
        let box = mask(id)
        let ctx = context([box], box)
        let sets = ViewerHandleSets.active(for: ctx.clip, on: TimelineLayer(clips: []), in: .empty, selectedEffectID: box.id)
        #expect(sets.count == 2 && sets[0] is AnchoredShapeHandles && sets[1] is DeclaredHandles)
        let set = AnchoredShapeHandles(effectID: box.id)
        #expect(set.handles(ctx).map(\.id) == [.anchor])
        #expect(set.handles(ctx).first?.place == CGPoint(x: 960, y: 540))
        #expect(set.area(at: CGPoint(x: 1100, y: 560), ctx) == .move)
        #expect(set.area(at: CGPoint(x: 1200, y: 540), ctx) == nil)
        // The corner of an ellipse's box is outside it.
        #expect(set.area(at: CGPoint(x: 1155, y: 635), ctx) == (id == "ellipseMask" ? nil : .move))
        #expect(numbers(dragged(.move, by: CGVector(dx: 30, dy: -20), box), "maskCenter") == [30, -20])
    }

    @Test(arguments: ["rectangleMask", "ellipseMask"])
    func movingTheAnchorLeavesTheMaskWhereItIs(id: String) throws {
        let box = mask(id, ["maskCenter": [50, 20], "maskAngle": [30]])
        // Through a Transform below that turns, scales and flips it.
        var below = Effect(kind: .transform)
        below.changeControl(.rotation) { $0.number = AnimatedValue(ComponentValue(values: [40])) }
        below.changeControl(.scale) { $0.number = AnimatedValue(ComponentValue(values: [-50, 80])) }
        let moved = try #require(dragged(.anchor, by: CGVector(dx: 37, dy: 23), box, below: [below]))
        #expect(numbers(moved, "maskAnchor") != [0, 0] && numbers(moved, "maskCenter") != [50, 20])
        #expect(close(outline(moved, below: [below]), outline(box, below: [below])))
        // The crosshair is where it was dragged, to a tenth of a percent.
        let was = AnchoredShapeHandles(effectID: box.id).handles(context([box, below], box))[0].place
        let now = AnchoredShapeHandles(effectID: box.id).handles(context([moved, below], moved))[0].place
        #expect(close([Double(now.x - was.x), Double(now.y - was.y)], [37, 23], within: 0.3))
    }

    @Test func theAnchorCatchesOnCornersAndGoesHome() throws {
        let box = mask()
        let caught = try #require(dragged(.anchor, by: CGVector(dx: 197, dy: 104), box))
        #expect(numbers(caught, "maskAnchor") == [100, 100] && close(numbers(caught, "maskCenter"), [200, 100]))
        // Option doesn't catch, and takes a tenth.
        let fine = try #require(dragged(.anchor, by: CGVector(dx: 100, dy: 0), box, option: true))
        #expect(close(numbers(fine, "maskAnchor"), [5, 0]))
        let ctx = context([caught], caught), set = AnchoredShapeHandles(effectID: caught.id)
        let home = set.reset(.anchor, ctx)?.applied(to: ctx.clip).effect(id: caught.id)
        #expect(numbers(home, "maskAnchor") == [0, 0] && close(numbers(home, "maskCenter"), [0, 0]))
        let corner = set.keyTargets(ctx)[1].actions.first { $0.name == "Move to Top Left Corner" }?.edit(ctx)?.applied(to: ctx.clip).effect(id: caught.id)
        #expect(numbers(corner, "maskAnchor") == [-100, -100] && close(numbers(corner, "maskCenter"), [-200, -100]))
    }

    /// With the anchor on the right edge the size's handles are on the
    /// others, and that edge stays.
    @Test func sizingKeepsTheAnchorsEdge() throws {
        let box = mask("rectangleMask", ["maskAnchor": [100, 100], "maskCenter": [200, 100]])
        let handles = DeclaredHandles(effectID: box.id).handles(context([box], box))
        #expect(close(handles.flatMap { [Double($0.place.x), Double($0.place.y)] }, [760, 540, 960, 440, 712, 640]))
        let wider = try declared("Width", by: CGVector(dx: -100, dy: 0), box)
        #expect(close(numbers(wider, "maskSize"), [500, 200]))
        #expect(close(outline(wider), [660, 440, 1160, 440, 1160, 640, 660, 640]))
        let taller = try declared("Height", by: CGVector(dx: 0, dy: -50), box)
        #expect(close(numbers(taller, "maskSize"), [400, 250]))
        #expect(close(outline(taller), [760, 390, 1160, 390, 1160, 640, 760, 640]))
        // A press that goes nowhere changes nothing, turned and off center.
        let turned = mask("rectangleMask", ["maskAnchor": [-40, 70], "maskCenter": [12, 34], "maskAngle": [205]])
        for name in ["Width", "Height", "Angle"] {
            let same = try declared(name, by: CGVector(dx: 1e-7, dy: 0), turned)
            #expect(close(outline(same), outline(turned)), "\(name)")
        }
    }

    @Test func turningGoesAboutTheAnchor() throws {
        // The anchor on the left edge: the handle, off the right one,
        // dragged from straight right to straight down.
        let left = mask("rectangleMask", ["maskAnchor": [-100, 0], "maskCenter": [-200, 0]])
        let down = try declared("Angle", by: CGVector(dx: -448, dy: 448), left)
        #expect(close(numbers(down, "maskAngle"), [90]) && numbers(down, "maskCenter") == [-200, 0])
        #expect(close(outline(down), [860, 540, 860, 940, 660, 940, 660, 540]))
        // On the right edge its handle is off the left one, from straight
        // left to straight up: a quarter clockwise too.
        let right = mask("rectangleMask", ["maskAnchor": [100, 0], "maskCenter": [200, 0]])
        let up = try declared("Angle", by: CGVector(dx: 448, dy: -448), right)
        #expect(close(numbers(up, "maskAngle"), [90]))
    }

    /// Every keyframe of the position shifts, so the move stays as it was.
    @Test func anAnimatedPositionShiftsAsAWhole() throws {
        let later = CMTime(value: 2, timescale: 1)
        var box = mask()
        box.changeControl(control("maskCenter")) {
            $0.number.setAnimated(true, at: .zero)
            $0.number.set(ComponentValue(values: [300, 60]), at: later)
        }
        let moved = try #require(dragged(.anchor, by: CGVector(dx: 200, dy: 0), box))
        #expect(moved.control(control("maskCenter"))?.number.keyframes.count == 2)
        #expect(close(numbers(moved, "maskCenter", at: later), [500, 60]))
        #expect(close(outline(moved, at: later), outline(box, at: later)))
    }

    /// A mask saved before there was an anchor has no control for it.
    @Test func anOlderMaskGetsTheControl() throws {
        var box = mask()
        box.controls.removeAll { $0.kind == control("maskAnchor") }
        #expect(AnchoredShapeHandles(effectID: box.id).handles(context([box], box)).first?.value == "0%, 0%")
        let moved = try #require(dragged(.anchor, by: CGVector(dx: -200, dy: 0), box))
        #expect(numbers(moved, "maskAnchor") == [-100, 0])
        #expect(close(outline(moved), outline(box)))
    }

    @Test func theArrowsMoveEach() {
        let box = mask()
        let ctx = context([box], box), set = AnchoredShapeHandles(effectID: box.id)
        #expect(set.keyTargets(ctx).map(\.name) == ["Center", "Anchor"])
        #expect(numbers(set.nudge(.move, .right, step: .large, ctx)?.applied(to: ctx.clip).effect(id: box.id), "maskCenter") == [10, 0])
        let nudged = set.nudge(.anchor, .down, step: .normal, ctx)?.applied(to: ctx.clip).effect(id: box.id)
        #expect(numbers(nudged, "maskAnchor") == [0, 1] && close(numbers(nudged, "maskCenter"), [0, 1]))
    }
}
