import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

/// What the Transition Designer works out and changes of a transition
/// (docs/transition-designer.md).
@Suite struct TransitionDesignTests {
    /// One asset, ten seconds. A plays 0–4 s of it from 0 s, and B from
    /// 4 s: three seconds, from `bTrimStart` of it.
    private struct Fixture {
        var project = EditingProject.empty
        var t: UUID
        var layer: UUID
        var a: UUID
        var b: UUID

        init(bTrimStart: Double = 6) throws {
            t = project.rootTimelineID
            let media = MediaClip(
                name: "Clip", kind: .video, url: nil, duration: seconds(10), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            let placed = project.importClip(media, intoTimeline: t)
            let made = try #require(placed)
            layer = made.layerID
            a = made.clipID
            project.trimClipEnd(a, in: t, layer: layer, to: seconds(4))
            let clip = TimelineClip(
                source: .media(media.id), startOffset: seconds(4), trimStart: seconds(bTrimStart), trimEnd: seconds(bTrimStart + 3)
            )
            b = clip.id
            project.timelines[0].layers[0].clips.append(clip)
        }

        func clip(_ id: UUID) -> TimelineClip? { project.clipAndLayer(id, in: t)?.clip }
    }

    @Test func itIsOnThePickedTransitionOrTheOneThereIs() throws {
        var clip = TimelineClip(source: .graphic, startOffset: .zero, trimStart: .zero, trimEnd: seconds(4))
        #expect(clip.designedTransition() == nil)
        clip.transitionOut = ClipTransition(kind: .iris, duration: seconds(1))
        #expect(clip.designedTransition() == .trailing && clip.designedTransition(picked: .leading) == .trailing)
        clip.transitionIn = ClipTransition(kind: .wipe, duration: seconds(1))
        #expect(clip.designedTransition() == .leading && clip.designedTransition(picked: .trailing) == .trailing)
        // Sound has no picture to design.
        clip.transitionIn = ClipTransition(kind: .crossfade, duration: seconds(1))
        clip.transitionOut = nil
        #expect(clip.designedTransition() == nil)
    }

    @Test func itsSpanIsWhereItPlays() throws {
        var f = try Fixture()
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        let joined = try #require(f.project.transitionSpan(at: .leading, of: f.b, in: f.t))
        #expect(joined == TransitionSpan(start: seconds(3.5), end: seconds(4.5), cut: seconds(4)))
        #expect(joined.fraction(at: seconds(4)) == 0.5 && joined.fraction(at: seconds(5)) == nil)
        #expect(joined.middle == seconds(4) && abs(joined.time(at: 0.25).seconds - 3.75) < 1e-6)

        f.project.setTransition(.iris, at: .trailing, of: f.b, in: f.t, layer: f.layer)
        #expect(f.project.transitionSpan(at: .trailing, of: f.b, in: f.t) == TransitionSpan(start: seconds(6), end: seconds(7), cut: nil))
        #expect(f.project.transitionSpan(at: .leading, of: f.a, in: f.t) == nil)
    }

    /// A clip's menu opens on the transition it was opened over or nearest
    /// to, of the two at its ends or the one joining the next clip to it.
    @Test func aPressPicksTheTransitionNearestToIt() throws {
        var f = try Fixture()
        f.project.setTransition(.iris, at: .leading, of: f.a, in: f.t, layer: f.layer)
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        f.project.setTransition(.wipe, at: .trailing, of: f.b, in: f.t, layer: f.layer)
        func picked(_ at: Double, on clip: UUID) -> (clipID: UUID, edge: TransitionEdge)? { f.project.designedTransition(at: seconds(at), onClip: clip, in: f.t) }
        #expect(picked(0.2, on: f.a).map { $0 == (f.a, .leading) } == true)
        // The one joining B to A is B's, and A's menu opens it too.
        #expect(picked(3.2, on: f.a).map { $0 == (f.b, .leading) } == true)
        #expect(picked(4.7, on: f.b).map { $0 == (f.b, .leading) } == true)
        #expect(picked(6.5, on: f.b).map { $0 == (f.b, .trailing) } == true)
        #expect(picked(5.9, on: f.b).map { $0 == (f.b, .trailing) } == true)
        f.project.removeTransition(at: .trailing, of: f.b, in: f.t, layer: f.layer)
        #expect(picked(6.5, on: f.b).map { $0 == (f.b, .leading) } == true)
        f.project.removeTransition(at: .leading, of: f.b, in: f.t, layer: f.layer)
        #expect(picked(6.5, on: f.b) == nil)
    }

    @Test func anotherKindKeepsTheRest() throws {
        var f = try Fixture()
        f.project.setTransition(.wipe, at: .leading, of: f.b, in: f.t, layer: f.layer)
        f.project.applyJointEdit(.place(duration: seconds(1), lead: .zero), at: f.b, in: f.t, layer: f.layer)
        f.project.setTransitionCurve(TransitionCurve(preset: .easeIn), at: .leading, of: f.b, in: f.t, layer: f.layer)
        var options = TransitionOptions()
        options.direction = .up
        f.project.setTransitionOptions(options, at: .leading, of: f.b, in: f.t, layer: f.layer)
        f.project.setTransitionKind(.push, at: .leading, of: f.b, in: f.t)
        let changed = try #require(f.clip(f.b)?.transitionIn)
        #expect(changed.kind == .push && changed.duration == seconds(1) && changed.lead == .zero)
        #expect(changed.curve.preset == .easeIn && changed.options.direction == .up)
        // A transition of sound isn't one of pictures.
        f.project.setTransitionKind(.crossfade, at: .leading, of: f.b, in: f.t)
        #expect(f.clip(f.b)?.transitionIn?.kind == .push)
    }

    @Test func aJointSitsOnTheCutWhereItsFootageLetsIt() throws {
        var f = try Fixture()
        f.project.setTransition(.crossDissolve, at: .leading, of: f.b, in: f.t, layer: f.layer)
        #expect(f.project.transitionPlacement(of: f.b, in: f.t) == .centered)
        #expect(f.project.transitionPlacements(of: f.b, in: f.t) == Set(TransitionPlacement.allCases))
        for placement in TransitionPlacement.allCases {
            let lead = placement.lead(of: seconds(1), frame: CMTime(value: 1, timescale: 24))
            f.project.applyJointEdit(.place(duration: seconds(1), lead: lead), at: f.b, in: f.t, layer: f.layer)
            #expect(f.project.transitionPlacement(of: f.b, in: f.t) == placement)
        }
        // B plays from the start of its file: nothing of it to show before
        // the cut.
        var short = try Fixture(bTrimStart: 0)
        short.project.setTransition(.crossDissolve, at: .leading, of: short.b, in: short.t, layer: short.layer)
        #expect(short.project.transitionPlacement(of: short.b, in: short.t) == .starts)
        #expect(short.project.transitionPlacements(of: short.b, in: short.t) == [.starts])
    }

    // MARK: The curve

    @Test func thePartsOfACurveGoAlongIt() {
        #expect(TransitionCurve.linear.grips == [.point(0), .point(1)])
        let eased = TransitionCurve(preset: .easyEase)
        #expect(eased.grips == [.point(0), .handle(0, .outgoing), .handle(1, .incoming), .point(1)])
        #expect(eased.place(of: .handle(0, .incoming)) == nil && eased.place(of: .point(5)) == nil)
    }

    @Test func anEndIsPulledIntoAHandle() {
        var curve = TransitionCurve.linear
        let to = CGPoint(x: 0.4, y: 0)
        #expect(curve.pulled(by: .point(0), toward: to) == .handle(0, .outgoing) && curve.pulled(by: .point(1), toward: to) == .handle(1, .incoming))
        curve.move(curve.pulled(by: .point(0), toward: to), to: to)
        #expect(curve.place(of: .handle(0, .outgoing)) == CGPoint(x: 0.4, y: 0))
        #expect(curve.points[0].location == .zero)
        // Between the ends, the handle on the side it is pulled to.
        curve = .linear
        _ = curve.addPoint(after: nil)
        #expect(curve.pulled(by: .point(1), toward: CGPoint(x: 0.3, y: 0.5)) == .handle(1, .incoming))
        #expect(curve.pulled(by: .point(1), toward: CGPoint(x: 0.7, y: 0.5)) == .handle(1, .outgoing))
    }

    /// At a clip's open end only the inner end moves, and its length with it.
    @Test(arguments: [TransitionEdge.leading, .trailing])
    func anEndOfATransitionMoves(_ edge: TransitionEdge) throws {
        var made = try ColorDesignTests.solid([0.2, 0.4, 0.6, 1], [])
        let t = made.project.rootTimelineID, frame = try #require(made.project.timeline(id: t)?.frameDuration)
        made.project.editClip(made.clipID, in: t) {
            $0.setTransition(ClipTransition(kind: .iris, duration: CMTimeMultiply(frame, multiplier: 12)), at: edge)
        }
        let before = try #require(made.project.transitionSpan(at: edge, of: made.clipID, in: t))
        let inner: TransitionEdge = edge == .leading ? .trailing : .leading, by = CMTimeMultiply(frame, multiplier: 3)
        made.project.moveTransitionEnd(edge, by: by, ofTransitionAt: edge, of: made.clipID, in: t)
        #expect(made.project.transitionSpan(at: edge, of: made.clipID, in: t) == before)
        made.project.moveTransitionEnd(inner, by: by, ofTransitionAt: edge, of: made.clipID, in: t)
        let after = try #require(made.project.transitionSpan(at: edge, of: made.clipID, in: t))
        #expect(edge == .leading ? after.start == before.start : after.end == before.end)
        #expect(edge == .leading ? after.end == CMTimeAdd(before.end, by) : after.start == CMTimeAdd(before.start, by))
    }

    @Test func aPointIsAddedMovedAndTakenOff() {
        var curve = TransitionCurve(preset: .easyEase)
        let before = curve.value(at: 0.3)
        let added = curve.addPoint(after: nil)
        #expect(added == 1)
        #expect(abs(curve.value(at: 0.3) - before) < 1e-6)
        curve.move(.point(1), to: CGPoint(x: 0.5, y: 0.8))
        #expect(abs(curve.value(at: 0.5) - 0.8) < 1e-9)
        let first = curve.remove(.point(0)), last = curve.remove(.point(2))
        #expect(!first && !last)
        let middle = curve.remove(.point(1))
        #expect(middle && curve.points.count == 2)
        let handle = curve.remove(.handle(0, .outgoing))
        #expect(handle && curve.points[0].outHandle == nil)
    }

    // MARK: The session

    /// Undo in the designer puts a transition back; another designer's
    /// leaves transitions to the editor.
    @MainActor @Test func itsRunUndoesTransitionsAndNoOthers() throws {
        var f = try Fixture()
        f.project.setTransition(.wipe, at: .leading, of: f.b, in: f.t, layer: f.layer)
        let clip = try #require(f.clip(f.b)), key = KeyframeDesignerKey(timelineID: f.t, clipID: f.b)
        var written: KeyframeDesignSession.Parts?
        let session = KeyframeDesignSession(key: key, opened: .init(of: clip, withTransitions: true), write: { written = $0 })
        let other = KeyframeDesignSession(key: key, opened: .init(of: clip), write: { _ in })
        f.project.setTransitionKind(.iris, at: .leading, of: f.b, in: f.t)
        session.record(f.project, step: nil)
        other.record(f.project, step: nil)
        #expect(session.canUndo && session.isChanged(in: f.project))
        #expect(!other.canUndo && !other.isChanged(in: f.project))
        session.undo()
        #expect(written?.transitions?.wayIn?.kind == .wipe)
        // Written by the other, a transition stays as it is.
        var edited = try #require(f.clip(f.b))
        other.opened.write(into: &edited)
        #expect(edited.transitionIn?.kind == .iris)
    }
}
