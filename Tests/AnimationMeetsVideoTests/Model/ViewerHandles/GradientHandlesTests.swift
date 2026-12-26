import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// A selected shape's gradient in the viewer (see docs/gradients.md,
/// "Where it lies"): a 200 by 100 rectangle in the middle of a 1920 by
/// 1080 frame, from x = 860 to 1060 and y = 490 to 590.
@Suite struct GradientHandlesTests {
    private let frame = CGSize(width: 1920, height: 1080)

    private func shape(_ kind: GradientKind) -> (TimelineClip, Effect) {
        var effect = Effect(kind: .rectangle)
        effect.changeControl(.shapeSize) { $0.number = AnimatedValue(ComponentValue(values: [200, 100])) }
        effect.changeControl(.fill) { $0.setPaint(kind) }
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(seconds: 5, preferredTimescale: 600))
        clip.effects = [effect]
        return (clip, effect)
    }

    private func context(_ clip: TimelineClip, _ effect: Effect) -> HandleContext {
        HandleContext(clip: clip, sourceTime: .zero, frameSize: frame, pictureRect: CGRect(origin: .zero, size: frame), selectedEffectID: effect.id)
    }

    /// The handles of its Fill's gradient, or a Stroke effect's Stroke's.
    private func handles(_ effect: Effect) -> GradientHandles {
        GradientHandles(effectID: effect.id, controlID: effect.control(effect.kind == .stroke ? .stroke : .fill)?.id ?? UUID())
    }

    private func gradient(of clip: TimelineClip, _ effect: Effect) -> PaintGradient? {
        clip.effect(id: effect.id)?.control(.fill)?.gradient(at: .zero)
    }

    @Test func aLinearGradientHasItsEndsAndStopsOnItsLine() {
        let (clip, effect) = shape(.linear)
        let shown = handles(effect).handles(context(clip, effect))
        let byName = Dictionary(uniqueKeysWithValues: shown.map { ($0.name, $0.place) })
        // Across the middle of the rectangle, left to right.
        #expect(byName["Gradient Start"] == CGPoint(x: 860, y: 540))
        #expect(byName["Gradient End"] == CGPoint(x: 1060, y: 540))
        // The stops a little below the line, clear of the ends.
        let below = CGFloat(GradientHandles.stopOffset)
        #expect(byName["Gradient Stop 1"] == CGPoint(x: 860, y: 540 + below))
        #expect(byName["Gradient Stop 2"] == CGPoint(x: 1060, y: 540 + below))
        #expect(shown.first { $0.name == "Gradient Focal Point" } == nil)
        // The line, and a guide from each stop back to it.
        #expect(handles(effect).outlines(context(clip, effect)).count == 3)
        // None without a gradient.
        let plain = Effect(kind: .rectangle)
        #expect(!GradientHandles.applies(to: plain, control: plain.control(.fill)?.id))
    }

    /// A Stroke effect's gradient lies over the outline it strokes, as the
    /// compositor lays it, not over the frame.
    @Test func aStrokeEffectsGradientLiesOverWhatItOutlines() {
        let (rectangle, _) = shape(.linear)
        var stroke = Effect(kind: .stroke)
        stroke.changeControl(.stroke) { $0.enabled = true; $0.setPaint(.linear) }
        var clip = rectangle
        clip.effects.append(stroke)
        let shown = handles(stroke).handles(context(clip, stroke))
        let byName = Dictionary(uniqueKeysWithValues: shown.map { ($0.name, $0.place) })
        #expect(byName["Gradient Start"] == CGPoint(x: 860, y: 540))
        #expect(byName["Gradient End"] == CGPoint(x: 1060, y: 540))
    }

    @Test func draggingAnEndMovesItsShareOfTheBounds() throws {
        let (clip, effect) = shape(.linear)
        var drag = HandleDrag(handle: .named("gradient.end"), start: CGPoint(x: 1060, y: 540))
        drag.now = CGPoint(x: 1010, y: 565)
        let edit = try #require(handles(effect).edit(drag, context(clip, effect)))
        var after = clip
        edit.change(&after)
        let moved = try #require(gradient(of: after, effect))
        // 50 of 200 pixels left, 25 of 100 down.
        #expect(abs(moved.end.x - 0.75) < 1e-9 && abs(moved.end.y - 0.75) < 1e-9)
    }

    @Test func aStopMovesAlongTheLineToWhereThePointerIsNearest() throws {
        let (clip, effect) = shape(.linear)
        var drag = HandleDrag(handle: .named("gradient.stop.1"), start: CGPoint(x: 1060, y: 540))
        // Above the line, a quarter of the way along.
        drag.now = CGPoint(x: 910, y: 500)
        let edit = try #require(handles(effect).edit(drag, context(clip, effect)))
        var after = clip
        edit.change(&after)
        #expect(abs((gradient(of: after, effect)?.stops[1].location ?? 0) - 0.25) < 1e-9)
    }

    @Test func aRadialGradientsFocalPointStaysInsideItsEdge() throws {
        let (clip, effect) = shape(.radial)
        let shown = handles(effect).handles(context(clip, effect))
        let focal = try #require(shown.first { $0.name == "Gradient Focal Point" })
        #expect(focal.place == CGPoint(x: 960, y: 540))
        var drag = HandleDrag(handle: .named("gradient.focal"), start: focal.place)
        drag.now = CGPoint(x: 2000, y: 540)
        let edit = try #require(handles(effect).edit(drag, context(clip, effect)))
        var after = clip
        edit.change(&after)
        let moved = try #require(gradient(of: after, effect))
        #expect(hypot(Double(moved.focal.x), Double(moved.focal.y)) < 1)
    }

    // MARK: When they show

    /// Only while the Fill or Stroke that paints it is highlighted, and
    /// that one's alone: with both painting one, each its own.
    @Test func theyShowForTheControlHighlighted() throws {
        var (clip, effect) = shape(.linear)
        effect.changeControl(.stroke) { $0.enabled = true; $0.setPaint(.radial) }
        clip.effects = [effect]
        let fill = try #require(effect.control(.fill)?.id), stroke = try #require(effect.control(.stroke)?.id)
        let width = try #require(effect.control(.strokeWidth)?.id)
        func sets(_ control: UUID?) -> [any ViewerHandleSet] {
            ViewerHandleSets.active(
                for: clip, on: TimelineLayer(clips: [clip]), in: .empty, selectedEffectID: effect.id, selectedControlID: control
            )
        }
        for id in [fill, stroke] {
            #expect(sets(id).count == 1)
            #expect((sets(id).first as? GradientHandles)?.controlID == id)
        }
        // The effect alone, or another control of it: the shape's own.
        for id in [nil, width] { #expect(!sets(id).isEmpty && !sets(id).contains { $0 is GradientHandles }) }
        // Turned off, it paints nothing to show.
        clip.effects[0].changeControl(.stroke) { $0.enabled = false }
        #expect(!sets(stroke).contains { $0 is GradientHandles })
    }

    // MARK: The angle

    /// Turned a quarter, the line runs down the rectangle, from edge to
    /// edge as it did across it, and the handles are there.
    @Test func theHandlesAreWhereTheAnglePutsTheLine() throws {
        var (clip, effect) = shape(.linear)
        clip.effects[0].changeControl(.fill) { $0.editGradient(at: .zero) { $0.turn = 90 } }
        effect = clip.effects[0]
        #expect(handles(effect).size(context(clip, effect)) == CGSize(width: 200, height: 100))
        let byName = Dictionary(uniqueKeysWithValues: handles(effect).handles(context(clip, effect)).map { ($0.name, $0.place) })
        let start = try #require(byName["Gradient Start"]), end = try #require(byName["Gradient End"])
        #expect(hypot(start.x - 960, start.y - 490) < 1e-6)
        #expect(hypot(end.x - 960, end.y - 590) < 1e-6)
    }

    /// An end dragged lands where the pointer is, and the angle is the
    /// line's there.
    @Test func anEndDraggedWithAnAngleLandsAtThePointer() throws {
        var (clip, effect) = shape(.linear)
        clip.effects[0].changeControl(.fill) { $0.editGradient(at: .zero) { $0.turn = 90 } }
        effect = clip.effects[0]
        var drag = HandleDrag(handle: .named("gradient.end"), start: CGPoint(x: 960, y: 590))
        drag.now = CGPoint(x: 1000, y: 570)
        let edit = try #require(handles(effect).edit(drag, context(clip, effect)))
        var after = clip
        edit.change(&after)
        let end = try #require(handles(effect).handles(context(after, effect)).first { $0.name == "Gradient End" }?.place)
        #expect(hypot(end.x - 1000, end.y - 570) < 1e-6)
        let angle = try #require(gradient(of: after, effect)?.angle(in: CGSize(width: 200, height: 100)))
        // From (960, 490) to there.
        #expect(abs(angle - atan2(80, 40) * 180 / .pi) < 1e-6)
    }
}
