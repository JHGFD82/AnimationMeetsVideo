import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// Where a mask drawn goes and how it joins what is picked
/// (docs/mask-designer.md, "Drawing on the picture").
@Suite struct MaskDrawingTests {
    private struct Rig {
        var project = EditingProject.empty
        let clipID: UUID
        var setting: PenTool.Setting

        init() throws {
            var made = EditingProject.empty
            let id = made.rootTimelineID
            let added = made.addShapeLayer(.rectangle, to: id)
            let shape = try #require(added)
            clipID = shape.clipID
            setting = PenTool.Setting(
                timelineID: id, time: .zero, selection: TimelineSelection(timelineID: id, layerID: shape.layerID, timelineClipID: shape.clipID)
            )
            project = made
        }

        var clip: TimelineClip { project.clipAndLayer(clipID, in: setting.timelineID)!.clip }

        /// A marquee drawn from one place in the frame to another, picked
        /// after, as the viewer does it.
        @discardableResult
        mutating func draw(
            _ shape: TraceTool.Marquee.Shape = .rectangle, _ mode: MaskCombining? = nil,
            from a: CGPoint = CGPoint(x: 200, y: 100), to b: CGPoint = CGPoint(x: 600, y: 300)
        ) throws -> UUID {
            let aim = try TraceTool.aim(in: project, setting, adding: mode).get()
            let marquee = try #require(TraceTool.Marquee(from: a, to: b, aim))
            project = TraceTool.project(of: aim, drawing: marquee, shape, timelineID: setting.timelineID)
            setting.selectedEffectID = aim.target.effectID
            return aim.target.effectID
        }

        func numbers(_ id: UUID, _ name: String) -> [Double]? {
            clip.effect(id: id)?.controls.first { $0.kind.savedName == name }?.values(at: .zero)
        }
    }

    @Test func modifiersSayHowAShapeJoins() {
        #expect(MaskDrawing.joining(shift: true, option: false, picked: nil) == .add)
        #expect(MaskDrawing.joining(shift: false, option: true, picked: .add) == .subtract)
        #expect(MaskDrawing.joining(shift: true, option: true, picked: nil) == .intersect)
        #expect(MaskDrawing.joining(shift: false, option: false, picked: .difference) == .difference)
        #expect(MaskDrawing.joining(shift: false, option: false, picked: nil) == nil)
    }

    @Test func aMarqueeIsABoxWhereItWasDragged() throws {
        var rig = try Rig()
        let frame = try #require(rig.project.timeline(id: rig.setting.timelineID)).frameSize
        let id = try rig.draw()
        let effect = try #require(rig.clip.effect(id: id))
        #expect(effect.kind.rawValue == "rectangleMask")
        #expect(effect.part == nil)
        let center = try #require(rig.numbers(id, "maskCenter"))
        #expect(abs(center[0] - (400 - frame.width / 2)) < 0.05)
        #expect(abs(center[1] - (200 - frame.height / 2)) < 0.05)
        #expect(rig.numbers(id, "maskSize") == [400, 200])
        #expect(rig.numbers(id, "maskFeather") == [0])
        #expect(rig.numbers(id, "maskAngle") == [0])
    }

    /// With the Mask Designer open, a shape drawn before its mask is
    /// picked, or with another effect picked, is a part of its mask.
    @Test(arguments: [false, true])
    func inTheMaskDesignerAShapeIsAPartOfItsMask(otherPicked: Bool) throws {
        var rig = try Rig()
        let id = rig.setting.timelineID
        let added = rig.project.addEffect(.combinedMask, toClip: rig.clipID, in: id)
        let mask = try #require(added)
        rig.setting.designedMask = PenTool.DesignedMask(clipID: rig.clipID, maskID: mask)
        if otherPicked {
            let other = rig.project.addEffect(.pathMask, toClip: rig.clipID, in: id)
            rig.setting.selectedEffectID = other
        }
        let drawn = try rig.draw()
        #expect(rig.clip.effect(id: drawn)?.part?.mask == mask)
        // The next is a part beside it, not in its place, when added.
        let next = try rig.draw(.ellipse, .add)
        #expect(next != drawn)
        #expect(rig.clip.effect(id: next)?.part?.mask == mask)
    }

    /// With nothing held a second one takes the first's place, and keeps
    /// what isn't its shape.
    @Test func anotherReplacesTheOnePicked() throws {
        var rig = try Rig()
        let first = try rig.draw()
        rig.project.editEffect(first, ofClip: rig.clipID, in: rig.setting.timelineID) { effect in
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "maskFeather" {
                effect.controls[index].number.value = ComponentValue(values: [12])
            }
        }
        let second = try rig.draw(.ellipse, from: .zero, to: CGPoint(x: 100, y: 100))
        #expect(second == first)
        #expect(rig.clip.effects.filter { $0.kind.canBeMaskPart }.count == 1)
        #expect(rig.clip.effect(id: second)?.kind.rawValue == "ellipseMask")
        #expect(rig.numbers(second, "maskSize") == [100, 100])
        #expect(rig.numbers(second, "maskFeather") == [12])
        // A lasso over it too.
        let aim = try TraceTool.aim(in: rig.project, rig.setting).get()
        #expect(aim.target.effectID == first)
        #expect(aim.project.clipAndLayer(rig.clipID, in: rig.setting.timelineID)?.clip.effect(id: first)?.kind == .pathMask)
    }

    /// Drawn again, a mask is where it was drawn, whatever its anchor.
    @Test func aRedrawnMarqueeKeepsItsAnchor() throws {
        var rig = try Rig()
        let id = try rig.draw()
        let plain = try #require(rig.numbers(id, "maskCenter"))
        rig.project.editEffect(id, ofClip: rig.clipID, in: rig.setting.timelineID) { effect in
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "maskAnchor" {
                effect.controls[index].number.value = ComponentValue(values: [100, -50])
            }
        }
        for shape in [TraceTool.Marquee.Shape.rectangle, .ellipse] {
            try rig.draw(shape)
            #expect(rig.numbers(id, "maskAnchor") == [100, -50])
            // 400 by 200: half the width right, a quarter of the height up.
            #expect(rig.numbers(id, "maskCenter") == [plain[0] + 200, plain[1] - 50])
        }
    }

    /// Keyframes made by hand aren't thrown away for a new shape.
    @Test func anAnimatedMarqueeIsNotReplaced() throws {
        var rig = try Rig()
        let first = try rig.draw()
        rig.project.editEffect(first, ofClip: rig.clipID, in: rig.setting.timelineID) { effect in
            for index in effect.controls.indices where effect.controls[index].kind.savedName == "maskSize" {
                effect.controls[index].number.setAnimated(true, at: .zero)
            }
        }
        let before = rig.clip.effect(id: first)
        let second = try rig.draw()
        #expect(second != first)
        #expect(rig.clip.effect(id: first) == before)
    }

    /// A shape added to a mask of its own makes the two one Combined Mask,
    /// and those after it are parts too.
    @Test func addingMakesACombinedMask() throws {
        var rig = try Rig()
        let first = try rig.draw()
        let second = try rig.draw(.ellipse, .subtract)
        let mask = try #require(rig.clip.stackEffects.last { $0.kind == .combinedMask })
        #expect(rig.clip.effects.maskParts(of: mask.id).map(\.id) == [first, second])
        #expect(rig.clip.effects.maskParts(of: mask.id).map { $0.part?.mode } == [.intersect, .subtract])
        let third = try rig.draw(.rectangle, .add)
        #expect(rig.clip.effects.maskParts(of: mask.id).map(\.id) == [first, second, third])
        // Replacing a part keeps its place and mode.
        rig.setting.selectedEffectID = second
        #expect(try rig.draw(.rectangle) == second)
        #expect(rig.clip.effects.maskParts(of: mask.id).map(\.id) == [first, second, third])
        #expect(rig.clip.effect(id: second)?.part?.mode == .subtract)
    }

    @Test func takingAwayFromNothingTakesFromThePicture() throws {
        var rig = try Rig()
        let id = try rig.draw(.rectangle, .subtract)
        let part = try #require(rig.clip.effect(id: id)?.part)
        #expect(part.mode == .subtract)
        #expect(rig.clip.effects.maskParts(of: part.mask).count == 1)
    }

    /// Add Part's empty Path Mask is what the next shape fills, in its
    /// region.
    @Test func aPartWaitingForItsShapeIsFilled() throws {
        var rig = try Rig()
        let id = rig.setting.timelineID
        let region = try rig.draw()
        try rig.draw(.ellipse, .add)
        let mask = try #require(rig.clip.effect(id: region)?.part?.mask)
        let added = rig.project.addMaskPart(.pathMask, to: mask, within: region, ofClip: rig.clipID, in: id)
        let made = try #require(added)
        rig.setting.selectedEffectID = made
        #expect(try rig.draw(.rectangle, .subtract) == made)
        #expect(rig.clip.effect(id: made)?.part == MaskPart(mask: mask, mode: .subtract, within: region))
    }

    /// On a clip that is turned and scaled below the mask, a marquee
    /// dragged upright on the screen is turned back in the picture.
    @Test func aMarqueeOnATurnedClipIsTurnedBack() throws {
        var rig = try Rig()
        let id = rig.setting.timelineID
        let frame = try #require(rig.project.timeline(id: id)).frameSize
        rig.project.addEffect(.transform, toClip: rig.clipID, in: id)
        rig.project.editClip(rig.clipID, in: id) { clip in
            guard let index = clip.effects.firstIndex(where: { $0.kind == .transform }) else { return }
            clip.effects[index].changeControl(.rotation) { $0.number.value = ComponentValue(values: [30]) }
            // Below the mask, which goes before it.
            let turn = clip.effects.remove(at: index)
            var box = Effect(kind: .pathMask)
            box.changeControl(.path) { $0.setPath(FreePath(), at: .zero) }
            clip.effects += [box, turn]
            rig.setting.selectedEffectID = box.id
        }
        let middle = CGPoint(x: frame.width / 2, y: frame.height / 2)
        let drawn = try rig.draw(from: CGPoint(x: middle.x - 100, y: middle.y - 50), to: CGPoint(x: middle.x + 100, y: middle.y + 50))
        let angle = try #require(rig.numbers(drawn, "maskAngle")?.first)
        #expect(abs(abs(angle) - 30) < 0.2)
        #expect(rig.numbers(drawn, "maskSize") == [200, 100])
    }

    @Test func shiftKeepsAMarqueeSquare() {
        let a = CGPoint(x: 10, y: 10)
        #expect(TraceTool.corner(from: a, to: CGPoint(x: 50, y: 20), square: true) == CGPoint(x: 50, y: 50))
        #expect(TraceTool.corner(from: a, to: CGPoint(x: -20, y: 12), square: true) == CGPoint(x: -20, y: 40))
        #expect(TraceTool.corner(from: a, to: CGPoint(x: 50, y: 20), square: false) == CGPoint(x: 50, y: 20))
    }

    /// A lasso's path keeps to the hand's line in few points.
    @Test func aLassoIsAFewPoints() throws {
        let drag = InkFigure.outline().enumerated().compactMap { $0.offset % 5 == 0 ? $0.element : nil }
        let path = try #require(TraceTool.path(lassoing: drag))
        #expect(path.closed)
        #expect(path.vertices.count < drag.count / 2)
        #expect(InkFigure.matte(path).overlap(with: InkFigure.matte(drag)) > 0.97)
        #expect(TraceTool.path(lassoing: [CGPoint(x: 1, y: 1), CGPoint(x: 3, y: 3)]) == nil)
    }

    @Test func aSmootherLassoHasFewerPoints() throws {
        // A hand that shakes.
        let drag = InkFigure.outline().enumerated().map { i, point in CGPoint(x: point.x + (i % 7 < 3 ? 2.5 : -2.5), y: point.y) }
        let close = try #require(TraceTool.path(lassoing: drag, smoothing: 1)), loose = try #require(TraceTool.path(lassoing: drag, smoothing: 6))
        #expect(loose.vertices.count < close.vertices.count)
        #expect(InkFigure.matte(loose).overlap(with: InkFigure.matte(InkFigure.outline())) > 0.95)
    }

    /// The pen's new mask is a part of the Combined Mask picked.
    @Test func thePenAddsAPart() throws {
        var rig = try Rig()
        let made = rig.project.addEffect(.combinedMask, toClip: rig.clipID, in: rig.setting.timelineID)
        rig.setting.selectedEffectID = made
        var pen = PenState(mode: .mask)
        pen.join = .subtract
        let begun = try PenTool.begin(.place, on: nil, state: pen, in: rig.project, rig.setting).get()
        let effect = begun.project.clipAndLayer(rig.clipID, in: rig.setting.timelineID)?.clip.effect(id: begun.target.effectID)
        #expect(effect?.part == MaskPart(mask: made!, mode: .subtract))
    }
}
