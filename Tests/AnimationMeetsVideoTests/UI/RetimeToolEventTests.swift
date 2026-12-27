import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The Retime tool's drags with real events (see `EventHarness`; run with
/// `UI_EVENTS=1`): an edge dragged changes the clip's speed in the project,
/// through the same handlers the timeline's rows give a block.
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct RetimeToolEventTests {
    /// A project with one two-second clip from zero, edited as the block
    /// asks; the block is drawn from it.
    @MainActor @Observable
    final class Editing {
        var project = EditingProject.empty
        let layerID = UUID()
        let clipID = UUID()
        var retimes = 0
        var moves = 0

        init() {
            let clip = TimelineClip(id: clipID, source: .media(UUID()), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1))
            project.timelines[0].layers.append(TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip]))
        }

        var clip: TimelineClip { project.timelines[0].layer(id: layerID)!.clips[0] }
        var timelineID: UUID { project.rootTimelineID }

        var handlers: ClipBlockHandlers {
            var handlers = ClipBlockHandlers.inert(onMove: { [unowned self] _, _ in
                moves += 1
                return true
            })
            handlers.resolveMove = { start, _ in ClipMovePreview(start: CMTimeMaximum(.zero, start), layerID: nil, offsetY: 0) }
            handlers.resolveRetime = { [unowned self] edge, time in
                project.resolvedRetime(of: clipID, in: timelineID, layer: layerID, edge: edge, to: time)
            }
            handlers.onRetime = { [unowned self] edge, time in
                retimes += 1
                let before = clip
                project.retimeClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time)
                return clip != before
            }
            return handlers
        }
    }

    /// The block at 50 points a second: the clip is 100 points wide, from
    /// the window's left edge.
    private struct Block: View {
        let editing: Editing
        let box: LiveClipHandlers

        var body: some View {
            ClipBlockView(model: .sample(editing.clip, tool: .retime), handlers: box)
        }
    }

    private func harness(_ editing: Editing) -> EventHarness {
        EventHarness(Block(editing: editing, box: LiveClipHandlers(editing.handlers)), size: CGSize(width: 400, height: 40))
    }

    /// Dragging the end from 2 s to 4 s plays the same footage over twice
    /// the time: half speed, the start where it was.
    @Test func draggingTheEndPlaysTheClipAtTheNewSpeed() async throws {
        let editing = Editing()
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 99, y: 20), dragTo: CGPoint(x: 199, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 199, y: 20))
        try await waitUntil("the retime to be made") { editing.retimes == 1 }
        let clip = editing.clip
        let speed = clip.speed(atSource: .zero)
        let shownAtThree = clip.sourceTime(atTimelineTime: CMTime(value: 3, timescale: 1)).seconds
        #expect(speed == 50)
        #expect(clip.startOffset == .zero)
        #expect(abs(clip.endOffset.seconds - 4) < 0.05)
        #expect(clip.trimEnd == CMTime(value: 2, timescale: 1))
        #expect(abs(shownAtThree - 1.5) < 0.05)
    }

    /// The start dragged later speeds the clip up, its end where it was.
    @Test func draggingTheStartSpeedsTheClipUp() async throws {
        let editing = Editing()
        editing.project.timelines[0].layers[0].clips[0].startOffset = CMTime(value: 1, timescale: 1)
        let harness = harness(editing)
        // From 1 s (50 points) to 2 s (100 points): 2 s of footage in 1 s.
        try await harness.press(at: CGPoint(x: 51, y: 20), dragTo: CGPoint(x: 101, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 101, y: 20))
        try await waitUntil("the retime to be made") { editing.retimes == 1 }
        let clip = editing.clip
        #expect(abs(clip.speed(atSource: .zero) - 200) < 10)
        #expect(clip.endOffset == CMTime(value: 3, timescale: 1))
    }

    /// The block's middle isn't a handle, and with the Retime tool a drag
    /// there does nothing: a move would push the clips after it along.
    @Test func draggingTheMiddleMovesNothing() async throws {
        let editing = Editing()
        let harness = harness(editing)
        try await harness.press(at: CGPoint(x: 50, y: 20), dragTo: CGPoint(x: 150, y: 20))
        harness.mouse(.leftMouseUp, at: CGPoint(x: 150, y: 20))
        try await harness.settle(200)
        #expect(editing.moves == 0)
        #expect(editing.retimes == 0)
        #expect(editing.clip.startOffset == .zero)
        #expect(editing.clip.speed(atSource: .zero) == 100)
    }
}
}
