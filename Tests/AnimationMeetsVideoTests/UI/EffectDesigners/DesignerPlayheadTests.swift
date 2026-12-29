import AppKit
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }

/// Three solids in a row on one layer, each two seconds, for a designer to
/// open on the middle one.
private func threeInARow() throws -> (project: EditingProject, clips: [UUID]) {
    var project = EditingProject.empty
    let main = project.rootTimelineID
    let added = project.addShapeLayer(.solid, to: main, duration: seconds(2))
    let first = try #require(added)
    let source = try #require(project.clipBundle(first.clipID, in: main))
    var clips = [first.clipID]
    for start in [2.0, 4] {
        let pasted = project.paste(source, in: main, onto: first.layerID, at: seconds(start))
        clips.append(try #require(pasted).clipID)
    }
    return (project, clips)
}

/// Where the playhead may be in each designer (docs/timeline.md, "In the
/// designers").
@MainActor
@Suite struct DesignerPlayheadTests {
    /// A designer's controller over a player, seeking as the editor does.
    @MainActor private final class Rig {
        let hud = KeyframeGraphHUDs()
        let playback = PlaybackModel()
        let key: KeyframeDesignerKey
        let timeline: Timeline

        init(transition edge: TransitionEdge? = nil) throws {
            var (project, clips) = try threeInARow()
            let main = project.rootTimelineID
            if let edge {
                project.editClip(clips[1], in: main) { $0.setTransition(ClipTransition(kind: .iris, duration: seconds(1)), at: edge) }
            }
            key = KeyframeDesignerKey(timelineID: main, clipID: clips[1])
            timeline = try #require(project.timeline(id: main))
            hud.connect(playback: playback, undoManager: nil, projectState: nil, history: nil, windowID: nil) { [unowned self] time in
                let time = playback.held(time)
                hud.playhead = time
                playback.seek(to: time)
            }
            hud.update(project: project)
        }

        /// Where the playhead lands when sent to `time`.
        func landing(_ time: Double) -> CMTime {
            hud.onSeek(seconds(time))
            return hud.playhead
        }

        var frame: CMTime { timeline.frameDuration }
    }

    @Test func theMaskAndEffectDesignersHoldItToTheClipsFrames() throws {
        let rig = try Rig()
        let last = CMTimeSubtract(seconds(4), rig.frame)
        // It comes inside as one opens.
        #expect(rig.landing(5) == seconds(5))
        #expect(rig.hud.showMaskDesigner(rig.key, mask: nil) { _, _ in EmptyView() })
        #expect(rig.hud.playhead == last)
        #expect(rig.landing(0) == seconds(2))
        #expect(rig.landing(9) == last)
        #expect(rig.landing(3) == seconds(3))
        rig.hud.closeDesigner()
        #expect(rig.landing(0) == .zero)
        #expect(rig.landing(5) == seconds(5))

        #expect(rig.hud.showEffectDesigner(.color, rig.key, effect: nil) { _, _ in EmptyView() })
        #expect(rig.landing(0) == seconds(2))
        #expect(rig.landing(9) == last)
        rig.hud.closeDesigner()
        #expect(rig.playback.hold == nil)
        #expect(rig.playback.loop.window == nil)
    }

    /// The graph shows the first frame after the clip, for a move that goes
    /// on into the next one, and the playhead may be put on it.
    @Test func theKeyframeDesignerHoldsItToTheClipAndTheFrameAfter() throws {
        let rig = try Rig()
        rig.hud.showDesigner(rig.key, target: nil)
        #expect(rig.hud.playhead == seconds(2))
        #expect(rig.landing(1) == seconds(2))
        #expect(rig.landing(9) == seconds(4))
        rig.hud.closeDesigner()
        #expect(rig.landing(1) == seconds(1))
    }

    /// Past Clip Ends lets it anywhere, and brings it back when turned off.
    /// A designer that isn't of keyframes holds it all the same.
    @Test func pastClipEndsLetsItOutOfTheKeyframeDesignersClip() throws {
        let rig = try Rig()
        rig.hud.goesPastClip = true
        // It still comes to the clip as the designer opens.
        #expect(rig.landing(0.5) == seconds(0.5))
        rig.hud.showDesigner(rig.key, target: nil)
        #expect(rig.hud.playhead == seconds(2))
        #expect(rig.landing(0.5) == seconds(0.5))
        #expect(rig.landing(5.5) == seconds(5.5))
        #expect(rig.playback.hold == nil)
        rig.hud.goesPastClip = false
        #expect(rig.hud.playhead == seconds(4))
        #expect(rig.landing(0) == seconds(2))
        rig.hud.closeDesigner()

        rig.hud.goesPastClip = true
        #expect(rig.hud.showMaskDesigner(rig.key, mask: nil) { _, _ in EmptyView() })
        #expect(rig.landing(0) == seconds(2))
        rig.hud.closeDesigner()
    }

    /// A transition is seen by what is on either side of it, over two
    /// clips: what the chart shows, with the rest of the clip.
    @Test func theTransitionDesignerHoldsItToTheClipAndWhatTheChartShows() throws {
        let rig = try Rig(transition: .leading)
        #expect(rig.hud.showTransitionDesigner(rig.key, edge: .leading) { _ in EmptyView() })
        let span = try #require(rig.hud.project.transitionSpan(at: .leading, of: rig.key.clipID, in: rig.key.timelineID))
        let shown = TransitionCurveChart.shownRange(of: span, in: rig.timeline)
        #expect(shown.start < seconds(2))
        #expect(rig.landing(0) == rig.timeline.snappedToFrame(shown.start))
        #expect(rig.landing(9) == CMTimeSubtract(seconds(4), rig.frame))
    }
}

extension EventSuites {
/// The playhead in a designer opened in the editor, moved with real keys
/// and played (run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct DesignerPlayheadEventTests {
    @Test func theMaskDesignersPlayheadStaysOnTheClip() async throws {
        let (project, clips) = try threeInARow()
        let main = project.rootTimelineID, frame = try #require(project.timeline(id: main)).frameDuration
        let state = ProjectState(project)
        let history = ProjectHistory(project: project)
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs()
        let harness = EventHarness(
            MaskDesignerMenuTests.SurfaceHost(
                state: state, history: history, graphs: graphs, shown: .init(timelineID: main), canvas: ViewerCanvasState()
            ), size: CGSize(width: 1300, height: 900)
        )
        try await harness.settle(400)
        graphs.openMaskDesigner(KeyframeDesignerKey(timelineID: main, clipID: clips[1]))
        try await waitUntil("the designer to open") { graphs.maskDesign != nil }
        try await harness.settle(300)
        // It opened at the timeline's start, before the clip.
        #expect(graphs.playhead == seconds(2))
        harness.key(code: 123, characters: "\u{F702}")
        try await harness.settle(150)
        #expect(graphs.playhead == seconds(2))
        harness.key(code: 124, characters: "\u{F703}")
        try await harness.settle(150)
        #expect(graphs.playhead == CMTimeAdd(seconds(2), frame))

        // Played on, it stops on the clip's last frame.
        let playback = try #require(graphs.playback)
        try await waitUntil("the timeline to be ready to play") { playback.player.currentItem?.status == .readyToPlay }
        graphs.onTogglePlayback()
        try await waitUntil("playing") { playback.isPlaying }
        try await waitUntil("the end of the clip") { !playback.isPlaying }
        try await harness.settle(200)
        #expect(graphs.playhead == CMTimeSubtract(seconds(4), frame))
        harness.key(code: 124, characters: "\u{F703}")
        try await harness.settle(150)
        #expect(graphs.playhead == CMTimeSubtract(seconds(4), frame))
        graphs.discardDesignerChanges()
        try await harness.settle(200)
        graphs.onSeek(.zero)
        #expect(playback.currentTime == .zero)
    }

    /// A loop region set in a designer is undone there, with ⌘Z, and in the
    /// editor once the designer has closed.
    @Test func theLoopRegionIsUndoneInADesignerAndAfterIt() async throws {
        let (project, clips) = try threeInARow()
        let main = project.rootTimelineID
        let state = ProjectState(project)
        let history = ProjectHistory(project: project), undo = UndoManager()
        history.undoManager = undo
        history.current = { state.value }
        history.restore = { state.value = $0 }
        let graphs = KeyframeGraphHUDs()
        let harness = EventHarness(
            MaskDesignerMenuTests.SurfaceHost(
                state: state, history: history, graphs: graphs, shown: .init(timelineID: main), canvas: ViewerCanvasState()
            ), size: CGSize(width: 1300, height: 900)
        )
        try await harness.settle(400)
        let key = KeyframeDesignerKey(timelineID: main, clipID: clips[1])
        graphs.openMaskDesigner(key)
        try await waitUntil("the designer to open") { graphs.maskDesign != nil }
        try await harness.settle(300)
        let loop = try #require(graphs.playback).loop
        // C: a region over the clip.
        harness.key(code: 8, characters: "c")
        try await harness.settle(150)
        #expect(loop.region.map { CMTimeRange(start: $0.start, end: $0.end) } == CMTimeRange(start: seconds(2), end: seconds(4)))
        #expect(graphs.designerSession?.canUndo == true)
        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle(150)
        #expect(loop.region == nil)
        harness.key(code: 6, characters: "z", flags: [.command, .shift])
        try await harness.settle(150)
        #expect(loop.region?.start == seconds(2))

        graphs.discardDesignerChanges()
        try await harness.settle(300)
        #expect(loop.region?.start == seconds(2))
        #expect(undo.undoActionName == "Set Loop Region")
        undo.undo()
        #expect(loop.region == nil)
    }
}
}
