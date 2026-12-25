import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The range and pivots of a Text Animator or Text Behavior on the picture
/// (docs/text-designer.md, "On the picture").
@Suite struct TextRangeHandlesTests {
    private let frame = CGSize(width: 1920, height: 1080)

    private func stack(_ kind: EffectKind = .textBehavior, _ string: String = "HELLO", _ change: (inout Effect) -> Void = { _ in }) -> [Effect] {
        var text = Effect(kind: .text), motion = Effect(kind: kind)
        text.text = TextContent(string: string)
        change(&motion)
        return [text, motion]
    }

    private func context(_ effects: [Effect]) -> HandleContext {
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        clip.effects = effects
        return HandleContext(
            clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame), selectedEffectID: effects[1].id
        )
    }

    private func values(_ context: HandleContext, _ kind: ControlKind) -> [Double] {
        context.clip.effects[1].control(kind)?.values(at: .zero) ?? []
    }

    private func dragged(
        _ part: TextRangeHandles.Part, to place: CGPoint, _ context: HandleContext, option: Bool = false
    ) throws -> HandleContext {
        let set = TextRangeHandles(effectID: context.clip.effects[1].id)
        let handle = try #require(set.handles(context).first { $0.id == part.handle })
        var drag = HandleDrag(handle: handle.id, start: handle.place, option: option)
        drag.move(to: CGPoint(x: place.x, y: handle.place.y + place.y), about: nil, holdingWithin: 0)
        var after = context
        after.clip = try #require(set.edit(drag, context)).applied(to: context.clip)
        return after
    }

    @Test func theyTakeThePlaceOfTheTransformHandles() {
        let ctx = context(stack()), id = ctx.clip.effects[1].id
        let sets = ViewerHandleSets.active(for: ctx.clip, on: TimelineLayer(clips: [ctx.clip]), in: .empty, selectedEffectID: id)
        #expect(sets.contains { $0 is TextRangeHandles } && !sets.contains { $0 is TransformHandles })
        let set = TextRangeHandles(effectID: id)
        #expect(set.handles(ctx).map(\.name) == ["Start", "End", "First Pivot", "Last Pivot"])
        #expect(set.keyTargets(ctx).count == 4)
        let animated = context(stack(.textAnimator))
        #expect(TextRangeHandles(effectID: animated.clip.effects[1].id).handles(animated).map(\.name) == ["Start", "End"])
        // Nothing to hold with no letters, or on a path.
        #expect(TextRangeHandles(effectID: id).handles(context(stack(.textBehavior, ""))).isEmpty)
        var onPath = stack()
        onPath[0].changeControl(.textOnPath) { $0.choice = OnOff.on.rawValue }
        let followed = context(onPath)
        #expect(TextRangeHandles(effectID: followed.clip.effects[1].id).handles(followed).isEmpty)
    }

    /// An end goes to a gap between letters, or anywhere with Option.
    @Test func anEndStopsBetweenLetters() throws {
        let ctx = context(stack()), set = TextRangeHandles(effectID: ctx.clip.effects[1].id)
        let start = try #require(set.handles(ctx).first).place, end = try #require(set.handles(ctx).dropFirst().first).place
        #expect(start.x < end.x)
        let third = CGPoint(x: start.x + (end.x - start.x) * 0.37, y: 0)
        let snapped = try #require(values(try dragged(.start, to: third, ctx), .animatorStart).first)
        #expect(abs(snapped / 20 - (snapped / 20).rounded()) < 1e-6 && snapped > 0)
        let free = try #require(values(try dragged(.start, to: third, ctx, option: true), .animatorStart).first)
        #expect(abs(free / 20 - (free / 20).rounded()) > 1e-3)
        // The other end stays.
        #expect(values(try dragged(.start, to: third, ctx), .animatorEnd) == [100])
    }

    @Test func aPivotIsAPointOfItsLetter() throws {
        let ctx = context(stack()), set = TextRangeHandles(effectID: ctx.clip.effects[1].id)
        let pivot = try #require(set.handles(ctx).first { $0.name == "First Pivot" }).place
        let after = try dragged(.firstPivot, to: CGPoint(x: pivot.x, y: 20), ctx)
        let moved = values(after, .behaviorFirstPivot)
        #expect(moved.count == 2 && moved[0] == 50 && moved[1] > 50)
        #expect(values(after, .behaviorLastPivot) == [50, 50])
    }

    @Test func arrowsGoLetterByLetter() throws {
        let ctx = context(stack()), set = TextRangeHandles(effectID: ctx.clip.effects[1].id)
        func nudged(_ part: TextRangeHandles.Part, _ direction: NudgeDirection, _ step: NudgeStep) -> [Double]? {
            set.nudge(part.handle, direction, step: step, ctx)?.applied(to: ctx.clip).effects[1].control(part.control)?.values(at: .zero)
        }
        #expect(nudged(.start, .right, .normal) == [20])
        #expect(nudged(.end, .left, .normal) == [80])
        #expect(nudged(.start, .right, .fine) == [1])
        // From partway across a letter, to the next gap.
        #expect(TextRangeHandles.stepped(30, by: 1, of: 5) == 40)
        #expect(TextRangeHandles.stepped(30, by: -1, of: 5) == 20)
    }
}
