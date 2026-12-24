import CoreGraphics
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The open ripple's handles (docs/pattern-ripples.md, "In the designer").
struct RippleHandlesTests {
    private static let frame = CGSize(width: 1000, height: 600)

    private func make(_ source: RippleSource, _ values: [ControlKind: [Double]] = [:]) -> (set: RippleHandles, context: HandleContext) {
        var ripple = Effect(kind: .patternRipple)
        ripple.changeControl(.rippleFrom) { $0.choice = source.rawValue }
        ripple.setNumbers(.rippleLength, [400], at: .zero)
        for (kind, numbers) in values { ripple.setNumbers(kind, numbers, at: .zero) }
        var timeline = EditingProject.empty.timelines[0]
        timeline.frameSize = Self.frame
        var setup = PatternSetup(layout: .grid)
        setup.ripples = [Effect(kind: .patternRipple), ripple]
        timeline.pattern = setup
        return (RippleHandles(rippleID: ripple.id), HandleContext(
            clip: timeline.cellClip!, sourceTime: .zero, frameSize: Self.frame, pictureRect: CGRect(origin: .zero, size: Self.frame)
        ))
    }

    private func ripple(_ clip: TimelineClip) -> PatternRipple { PatternRipple(clip.effects[2], at: .zero, duration: nil)! }

    private func dragged(_ id: HandleID, by delta: CGVector, _ set: RippleHandles, _ context: HandleContext, _ change: (inout HandleDrag) -> Void = { _ in }) throws -> HandleContext {
        let handle = try #require(set.handles(context).first { $0.id == id })
        var drag = HandleDrag(handle: id, start: handle.place)
        drag.move(to: handle.place + delta, about: nil, holdingWithin: 0)
        change(&drag)
        var after = context
        if let edit = set.edit(drag, context) { after.clip = edit.applied(to: context.clip) }
        return after
    }

    @Test func thePointAndTheLengthAreDragged() throws {
        let (set, context) = make(.point, [.ripplePoint: [100, -50]])
        #expect(set.handles(context).map(\.place) == [CGPoint(x: 700, y: 250), CGPoint(x: 600, y: 250)])
        let moved = try dragged(RippleHandles.point, by: CGVector(dx: 30, dy: 12), set, context)
        #expect(ripple(moved.clip).point == CGPoint(x: 130, y: -38) && ripple(moved.clip).length == 400)
        let longer = try dragged(RippleHandles.length, by: CGVector(dx: 25, dy: 9), set, context)
        #expect(ripple(longer.clip).length == 500 && ripple(longer.clip).point == CGPoint(x: 100, y: -50))
        #expect(set.handles(longer).first?.place == CGPoint(x: 725, y: 250))
        // Nothing but the ripple changes, and with Shift only one way.
        #expect(moved.clip.effects[0] == context.clip.effects[0] && moved.clip.effects[1] == context.clip.effects[1])
        let straight = try dragged(RippleHandles.point, by: CGVector(dx: 30, dy: 12), set, context) { $0.shift = true }
        #expect(ripple(straight.clip).point == CGPoint(x: 130, y: -50))
    }

    @Test func aDirectionsHandleTurnsIt() throws {
        let (set, context) = make(.direction)
        #expect(set.handles(context).map(\.id) == [RippleHandles.length])
        let turned = try dragged(RippleHandles.length, by: CGVector(dx: -100, dy: 100), set, context)
        #expect(ripple(turned.clip).angle == 90 && ripple(turned.clip).length == 400)
        let handle = try #require(set.handles(turned).first)
        #expect(abs(handle.place.x - 500) < 1e-6 && abs(handle.place.y - 400) < 1e-6)
        let stepped = try dragged(RippleHandles.length, by: CGVector(dx: 0, dy: 60), set, context) { $0.shift = true }
        #expect(ripple(stepped.clip).angle == 30)
        // On past half a turn rather than back the other way.
        let (over, near) = make(.direction, [.rippleAngle: [175]])
        let past = try dragged(RippleHandles.length, by: CGVector(dx: 0, dy: -20), over, near)
        #expect(ripple(past.clip).angle > 180)
    }

    @Test func keysDoWhatADragDoes() throws {
        let (set, context) = make(.point)
        func nudged(_ id: HandleID, _ way: NudgeDirection, _ step: NudgeStep, _ set: RippleHandles, _ context: HandleContext) throws -> PatternRipple {
            ripple(try #require(set.nudge(id, way, step: step, context)).applied(to: context.clip))
        }
        #expect(try nudged(RippleHandles.point, .right, .large, set, context).point == CGPoint(x: 10, y: 0))
        #expect(try nudged(RippleHandles.point, .up, .normal, set, context).point == CGPoint(x: 0, y: -1))
        #expect(try nudged(RippleHandles.length, .left, .normal, set, context).length == 399)
        let (straight, along) = make(.direction)
        #expect(try nudged(RippleHandles.length, .down, .large, straight, along).angle == 15)
        #expect(try nudged(RippleHandles.length, .right, .large, straight, along).length == 410)
        // All that VoiceOver adjusts goes the way it says.
        for (set, context) in [(set, context), (straight, along)] {
            for target in set.keyTargets(context) {
                for axis in target.axes {
                    #expect(set.nudge(target.handle, axis.increment, step: .normal, context) != nil, "\(axis.name)")
                    #expect(set.nudge(target.handle, axis.decrement, step: .normal, context) != nil, "\(axis.name)")
                }
            }
        }
        #expect(set.reset(RippleHandles.point, context) == nil)
    }

    /// An Angle nothing changed gets no keyframe from a drag of the Length.
    @Test func onlyWhatChangesIsWritten() throws {
        let made = make(.direction), set = made.set
        var context = made.context
        context.clip.effects[2].changeControl(.rippleAngle) { $0.number.setAnimated(true, at: .zero) }
        context.sourceTime = CMTime(value: 1, timescale: 1)
        let before = context.clip.effects[2].control(.rippleAngle)
        let longer = try dragged(RippleHandles.length, by: CGVector(dx: 25, dy: 0), set, context)
        #expect(longer.clip.effects[2].control(.rippleAngle) == before && longer.clip != context.clip)
    }

    @Test func randomAndOneThatIsOffHaveNone() {
        let (set, context) = make(.random)
        #expect(set.handles(context).isEmpty && set.keyTargets(context).isEmpty && set.outlines(context).isEmpty)
        var off = make(.point)
        off.context.clip.effects[2].enabled = false
        #expect(off.set.handles(off.context).isEmpty)
    }

    /// What a handle writes lands in the pattern's ripple.
    @Test func theProjectKeepsIt() throws {
        var (project, pattern) = PatternSetupTests.project()
        let added = project.addRipple(.swell, toPattern: pattern), id = try #require(added)
        let clip = try #require(project.timeline(id: pattern)?.cellClip)
        let context = HandleContext(clip: clip, sourceTime: .zero, frameSize: Self.frame, pictureRect: .zero)
        let edit = try #require(RippleHandles(rippleID: id).nudge(RippleHandles.point, .right, step: .large, context))
        let edited = edit.applied(to: clip)
        project.editHandledClip(context, to: edited, in: pattern) { $0 = edited }
        #expect(project.timeline(id: pattern)?.pattern?.ripples.first?.control(.ripplePoint)?.values(at: .zero) == [10, 0])
    }
}
