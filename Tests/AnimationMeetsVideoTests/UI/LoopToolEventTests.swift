import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Loop tool's drags, and the Arrow's of a looped clip, with real events (see `EventHarness`; run with
/// `UI_EVENTS=1`): an edge dragged repeats the clip in the project, through
/// the same handlers the timeline's rows give a block.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct LoopToolEventTests {
    /// A project with one two-second clip from zero, edited as the block
    /// asks; the block is drawn from it.
    @MainActor @Observable
    final class Editing {
        var project = EditingProject.empty
        let layerID = UUID()
        let clipID = UUID()
        var loops = 0
        var moves = 0
        var iterations = 0
        var trims = 0
        var retimes = 0
        var clips: [TimelineClip] { project.timelines[0].layer(id: layerID)!.clips }

        init() {
            let media = MediaClip(
                name: "Shot", kind: .video, url: nil, duration: CMTime(value: 20, timescale: 1), frameRate: 24,
                colorSpace: .rec709, codecName: "ProRes 422"
            )
            project.addMedia(media)
            project.timelines[0].frameRate = 24
            let clip = TimelineClip(id: clipID, source: .media(media.id), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1))
            project.timelines[0].layers.append(TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip]))
        }

        var clip: TimelineClip { project.timelines[0].layer(id: layerID)!.clips.first(id: clipID)! }
        var timelineID: UUID { project.rootTimelineID }

        var handlers: ClipBlockHandlers {
            var handlers = ClipBlockHandlers.inert(onMove: { [unowned self] _, _ in
                moves += 1
                return true
            })
            handlers.resolveMove = { start, _ in ClipMovePreview(start: CMTimeMaximum(.zero, start), layerID: nil, offsetY: 0) }
            handlers.resolveLoop = { [unowned self] edge, time in
                project.resolvedLoopEdge(of: clipID, in: timelineID, layer: layerID, edge: edge, to: time)
            }
            handlers.onLoop = { [unowned self] edge, time in
                loops += 1
                let before = clip
                project.loopClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time)
                return clip != before
            }
            handlers.resolveLoopPoint = { [unowned self] index, time in
                project.resolvedLoopPoint(of: clipID, in: timelineID, layer: layerID, index: index, to: time)
            }
            handlers.resolveRetime = { [unowned self] edge, time in
                project.resolvedRetime(of: clipID, in: timelineID, layer: layerID, edge: edge, to: time)
            }
            handlers.onRetime = { [unowned self] edge, time in
                retimes += 1
                let before = clip
                project.retimeClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time)
                return clip != before
            }
            handlers.onSetIteration = { [unowned self] length in
                iterations += 1
                project.setIteration(of: clipID, in: timelineID, layer: layerID, lasting: length)
                return true
            }
            handlers.resolveLoopTrim = { [unowned self] edge, time, pieceID in
                project.resolvedLoopTrim(of: clipID, in: timelineID, layer: layerID, edge: edge, to: time, pieceID: pieceID)
            }
            handlers.onTrimEnd = { [unowned self] time in
                trims += 1
                project.trimClipEnd(clipID, in: timelineID, layer: layerID, to: time)
                return true
            }
            handlers.refusal = { [unowned self] in project.refusal(of: $0, for: clip, on: .video) }
            return handlers
        }
    }

    /// The block at 50 points a second: the clip is 100 points wide, from
    /// the window's left edge.
    private struct Block: View {
        let editing: Editing
        let box: LiveClipHandlers
        var tool = TimelineTool.loop

        var body: some View {
            ClipBlockView(model: .sample(editing.clip, tool: tool), handlers: box)
        }
    }

    private func harness(_ editing: Editing, tool: TimelineTool = .loop) -> EventHarness {
        EventHarness(Block(editing: editing, box: LiveClipHandlers(editing.handlers), tool: tool), size: CGSize(width: 400, height: 40))
    }

    /// Dragging the end from 2 s to 7 s plays the clip twice and a half, its
    /// speed and start as they were.
    @Test func draggingTheEndRepeatsTheClip() async throws {
        let editing = Editing()
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 99, y: 20), dragTo: CGPoint(x: 349, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 349, y: 20))
        try await waitUntil("the loop to be made") { editing.loops == 1 }
        let clip = editing.clip
        #expect(clip.loop == ClipLoop(start: .zero, length: CMTime(value: 2, timescale: 1)))
        #expect(clip.startOffset == .zero)
        #expect(abs(clip.endOffset.seconds - 7) < 0.05)
        #expect(clip.speed(atSource: .zero) == 100)
    }

    /// The start dragged earlier repeats it before itself, its end where
    /// it was.
    @Test func draggingTheStartRepeatsTheClipBeforeItself() async throws {
        let editing = Editing()
        editing.project.timelines[0].layers[0].clips[0].startOffset = CMTime(value: 4, timescale: 1)
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 201, y: 20), dragTo: CGPoint(x: 101, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 101, y: 20))
        try await waitUntil("the loop to be made") { editing.loops == 1 }
        #expect(abs(editing.clip.startOffset.seconds - 2) < 0.05)
        #expect(editing.clip.endOffset == CMTime(value: 6, timescale: 1))
        #expect(editing.clip.loop != nil)
    }

    /// Loops the clip to 7 s, so it has loop points at 2, 4 and 6 s.
    private func looped() -> Editing {
        let editing = Editing()
        editing.project.loopClip(
            editing.clipID, in: editing.timelineID, layer: editing.layerID, edge: .trailing, to: CMTime(value: 7, timescale: 1)
        )
        return editing
    }

    /// The second loop point, at 4 s, dragged to 6 s: three seconds each,
    /// and the clip ends where it did.
    @Test func draggingALoopPointChangesEveryIteration() async throws {
        let editing = looped()
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 200, y: 20), dragTo: CGPoint(x: 300, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 300, y: 20))
        try await waitUntil("the loop point to be moved") { editing.iterations == 1 }
        #expect(abs(editing.clip.placedIteration.seconds - 3) < 0.05)
        #expect(editing.clip.startOffset == .zero && editing.clip.endOffset == CMTime(value: 7, timescale: 1))
        #expect(editing.loops == 0 && editing.moves == 0)
    }

    /// The Retime tool changes every iteration: with loop points at 2, 4
    /// and 6 s, the one at 4 s stays put, so the end drawn in by half a
    /// second brings the start in too.
    @Test func retimingAnEdgeChangesEveryIteration() async throws {
        let editing = looped()
        let harness = harness(editing, tool: .retime)
        try await harness.press(at: CGPoint(x: 349, y: 20), dragTo: CGPoint(x: 324, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 324, y: 20))
        try await waitUntil("the retime to be made") { editing.retimes == 1 }
        let clip = editing.clip
        #expect(abs(clip.endOffset.seconds - 6.5) < 0.1)
        #expect(clip.loopPoints().contains(CMTime(value: 4, timescale: 1)))
        #expect(abs(clip.startOffset.seconds - 2.0 / 3) < 0.2)
        #expect(abs(clip.placedIteration.seconds - 5.0 / 3) < 0.1)
        #expect(abs((clip.iterations ?? 0) - 3.5) < 0.05)
        #expect(editing.trims == 0 && editing.loops == 0 && editing.moves == 0)
    }

    /// The Arrow breaks the last iteration, a second of one from 6 s, off
    /// and draws it out by half a second.
    @Test func theArrowBreaksAnIterationOff() async throws {
        let editing = looped()
        let harness = harness(editing, tool: .arrow)
        try await harness.press(at: CGPoint(x: 349, y: 20), dragTo: CGPoint(x: 374, y: 20))
        #expect(editing.clips.count == 1)
        harness.mouse(.leftMouseUp, at: CGPoint(x: 374, y: 20))
        try await waitUntil("the trim to be made") { editing.trims == 1 }
        #expect(editing.clips.count == 2)
        #expect(editing.clip.endOffset == CMTime(value: 6, timescale: 1))
        let piece = try #require(editing.clips.first { $0.id != editing.clipID })
        #expect(piece.loop == nil && piece.startOffset == CMTime(value: 6, timescale: 1))
        #expect(abs(piece.endOffset.seconds - 7.5) < 0.05)
    }

    /// Between loop points a drag still moves the clip.
    @Test func betweenLoopPointsADragMovesTheClip() async throws {
        let editing = looped()
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 150, y: 20), dragTo: CGPoint(x: 190, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 190, y: 20))
        try await waitUntil("the move to be made") { editing.moves == 1 }
        #expect(editing.iterations == 0)
    }

    /// As with the Retime tool, a drag of the middle moves the clip.
    @Test func draggingTheMiddleMovesTheClip() async throws {
        let editing = Editing()
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 50, y: 20), dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await waitUntil("the move to be made") { editing.moves == 1 }
        #expect(editing.loops == 0)
        #expect(editing.clip.loop == nil)
    }
}
}
