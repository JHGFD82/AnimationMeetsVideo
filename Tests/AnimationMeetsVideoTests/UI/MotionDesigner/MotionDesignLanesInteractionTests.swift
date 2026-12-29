import AVFoundation
import CoreMedia
import SwiftUI
import Testing
@testable import AnimationMeetsVideo

extension EventSuites {
/// The motion designer's time graph clicked with real events (see
/// `EventHarness`; run with `UI_EVENTS=1`).
@MainActor
@Suite(.serialized, .enabled(if: EventHarness.isEnabled), .eventsOneAtATime)
struct MotionDesignLanesInteractionTests {
    /// A four-second clip at 2 s, at 100%, in lanes 800 by 400 points.
    private static let size = CGSize(width: 800, height: 400)

    private func session() throws -> MotionDesignSession {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        return MotionDesignSession(run: run, project: project, playback: PlaybackModel())
    }

    /// Where the line is at `seconds`: the graph sits under the ruler, the
    /// loop bar and the footage, above one music lane, with its inset either side; the
    /// clip's four seconds of footage run up the whole of it.
    private func onLine(_ session: MotionDesignSession, at seconds: Double) -> CGPoint {
        let top = MotionDesignLanes.filmTop(showsLoop: TimelineAreaLayout.stored.showsLoop) + MotionDesignLanes.filmHeight + 14
        let bottom = Self.size.height - MotionDesignLanes.musicHeight - 14
        return CGPoint(x: session.x(of: seconds), y: bottom - CGFloat((seconds - 2) / 4) * (bottom - top))
    }

    private func points(_ session: MotionDesignSession) -> Int { session.run.pieces.reduce(0) { $0 + $1.map.points.count - 2 } }

    /// The lanes with Escape cancelling a drag, as the panel's keys do.
    private func lanesWithEscape(_ session: MotionDesignSession) -> some View {
        MotionDesignLanes(session: session)
            .background(KeyPressMonitor { event in
                guard event.keyCode == 53 else { return false }
                session.cancelDrag()
                return true
            })
    }

    @Test func escapeCancelsAClipMovedInTheStripForTheRestOfThePress() async throws {
        let session = try session()
        defer { session.end() }
        let before = session.run
        let harness = EventHarness(lanesWithEscape(session), size: Self.size)
        try await harness.settle()

        // The clip's middle, in the footage strip under the ruler.
        let grab = CGPoint(x: session.x(of: 4), y: MotionDesignLanes.filmTop(showsLoop: TimelineAreaLayout.stored.showsLoop) + MotionDesignLanes.filmHeight / 2)
        try await harness.press(at: grab, dragTo: CGPoint(x: grab.x + 40, y: grab.y))
        #expect(session.run != before)
        harness.escape()
        try await harness.settle()
        #expect(session.run == before)
        // Moving on doesn't take the drag up again, and nothing is recorded.
        harness.mouse(.leftMouseDragged, at: CGPoint(x: grab.x + 80, y: grab.y))
        try await harness.settle()
        harness.mouse(.leftMouseUp, at: CGPoint(x: grab.x + 80, y: grab.y))
        try await harness.settle(250)
        #expect(session.run == before)
        #expect(!session.canUndo)

        // The next press drags again.
        try await harness.press(at: grab, dragTo: CGPoint(x: grab.x + 40, y: grab.y))
        harness.mouse(.leftMouseUp, at: CGPoint(x: grab.x + 40, y: grab.y))
        try await harness.settle(250)
        #expect(session.run != before)
        #expect(session.canUndo)
    }

    @Test func aClickOffTheLineMovesThePlayheadAndAddsNothing() async throws {
        let session = try session()
        defer { session.end() }
        let marker = try #require(session.addMarker(toPiece: session.run.pieces[0].id, atTime: 5))
        #expect(session.selectedPoint?.id == marker)
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()

        // Well above the line at 3 s, still in the graph.
        let line = onLine(session, at: 3)
        try await harness.click(at: CGPoint(x: line.x, y: line.y - 80))
        #expect(abs(session.playhead - 3) <= session.secondsPerPoint)
        #expect(points(session) == 1)
        #expect(session.selectedPoint == nil)
    }

    @Test func aClickOnTheLineAddsASelectedMarkerThere() async throws {
        let session = try session()
        defer { session.end() }
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()

        try await harness.click(at: onLine(session, at: 4))
        #expect(points(session) == 1)
        let added = try #require(session.selectedPoint)
        #expect(abs(added.time.seconds - 4) <= session.secondsPerPoint)
        #expect(abs(session.playhead - 4) <= session.secondsPerPoint)
    }

    /// Where the line climbs steeply, as it does zoomed out, a click a few
    /// points beside it is on it: its height there is far from the
    /// pointer's, but the line itself is near.
    @Test func aClickBesideASteepLineAddsAMarkerOnIt() async throws {
        // A second of footage over 100 s, then 100 s of it in one second.
        var project = EditingProject.empty
        var clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 101, timescale: 1))
        clip.time.speed = AnimatedValue(100, keyframes: [
            Keyframe(time: .zero, value: 1, hold: true),
            Keyframe(time: CMTime(value: 1, timescale: 1), value: 10_000),
        ])
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()
        // Zoomed out to the whole clip, which is most of the width.
        session.fit()
        try await harness.settle()
        let before = points(session)

        let top = MotionDesignLanes.filmTop(showsLoop: TimelineAreaLayout.stored.showsLoop) + MotionDesignLanes.filmHeight + 14
        let bottom = Self.size.height - MotionDesignLanes.musicHeight - 14
        // Halfway up the last second, where the line all but stands up.
        let steep = 102.5
        let drafted = session.drafted(session.run.pieces[0])
        let up = drafted.sourceTime(atTimelineTime: CMTime(seconds: steep, preferredTimescale: ClipTimeMap.timescale)).seconds / 101
        try await harness.click(at: CGPoint(x: session.x(of: steep) - 3, y: bottom - CGFloat(up) * (bottom - top)))

        #expect(points(session) == before + 1)
        let added = try #require(session.selectedPoint)
        #expect(abs(added.time.seconds - steep) <= 3 * session.secondsPerPoint)
    }

    /// Points scrolled out of view stay picked, and those scrolled into
    /// view join them.
    @Test func aLassoAtTheEdgeScrollsOnToMorePoints() async throws {
        let session = try session()
        defer { session.end() }
        for time in [2.5, 3, 4, 5, 5.5] { session.addMarker(toPiece: session.run.pieces[0].id, atTime: time) }
        session.select(point: nil)
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()
        session.zoom(by: 15, aboutX: session.x(of: 2.2))
        try await harness.settle()
        let shown = session.visibleStart
        try #require(session.x(of: 4) > Self.size.width)

        let top = MotionDesignLanes.filmTop(showsLoop: TimelineAreaLayout.stored.showsLoop) + MotionDesignLanes.filmHeight + 6
        let bottom = Self.size.height - MotionDesignLanes.musicHeight - 6
        let start = CGPoint(x: session.x(of: 2.2), y: top), end = CGPoint(x: Self.size.width - 4, y: bottom)
        try await harness.press(at: start, dragTo: end)
        try await waitUntil("every point", limit: .seconds(15)) { session.pickedPoints.count == 5 }
        #expect(session.visibleStart > shown)
        harness.mouse(.leftMouseUp, at: end)
        try await harness.settle(250)
        #expect(session.pickedPoints.count == 5)
        #expect(!session.canUndo || points(session) == 5)
    }

    /// A point goes on with the graph while held at its edge.
    @Test func aPointHeldAtTheEdgeGoesOnWithTheGraph() async throws {
        let session = try session()
        defer { session.end() }
        let marker = try #require(session.addMarker(toPiece: session.run.pieces[0].id, atTime: 2.5))
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()
        session.zoom(by: 8, aboutX: session.x(of: 2.2))
        try await harness.settle()
        let edge = session.seconds(atX: Self.size.width)
        try #require(edge < 5)

        let start = onLine(session, at: 2.5), end = CGPoint(x: Self.size.width - 2, y: start.y)
        try await harness.press(at: start, dragTo: end)
        try await waitUntil("the point past what showed", limit: .seconds(15)) { (session.selectedPoint?.time.seconds ?? 0) > edge + 0.3 }
        harness.mouse(.leftMouseUp, at: end)
        try await harness.settle(250)
        #expect(session.selectedPoint?.id == marker)
        #expect((session.selectedPoint?.time.seconds ?? 0) > edge + 0.3)
    }

    @Test func hoveringSkimsWhileSkimmingIsOn() async throws {
        let defaults = UserDefaults.standard
        let remembered = defaults.object(forKey: Preferences.motionDesignerSkimming)
        defer { defaults.set(remembered, forKey: Preferences.motionDesignerSkimming) }
        let session = try session()
        defer { session.end() }
        // Skimming shows a frame only once the player has an item: here ten
        // seconds of nothing.
        let composition = AVMutableComposition()
        let track = try #require(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        track.insertEmptyTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 10, timescale: 1)))
        let player = session.playback.player
        player.replaceCurrentItem(with: AVPlayerItem(asset: composition))
        // Its time jumps to zero as it becomes ready, and the playhead
        // follows the player's jumps; the editor's player is ready long
        // before anyone skims, so the playhead is placed only after that.
        try await waitUntil("the player to be ready", every: .milliseconds(10)) { player.currentItem?.status == .readyToPlay }
        session.seek(to: 2)
        session.skims = true
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()
        let playhead = session.playhead

        // Over the graph at 4 s: the monitor shows 4 s, the playhead stays.
        harness.mouse(.mouseMoved, at: CGPoint(x: onLine(session, at: 4).x, y: 150))
        try await harness.settle()
        let skimmed = try #require(session.playback.skimTime)
        #expect(abs(skimmed.seconds - 4) <= session.timeline.frameDuration.seconds)
        #expect(abs(session.playhead - playhead) < 1e-6)
        #expect(abs(playhead - 2) < 1e-6)

        // Turned off, the skim ends and hovering shows nothing.
        session.skims = false
        #expect(session.playback.skimTime == nil)
        harness.mouse(.mouseMoved, at: CGPoint(x: onLine(session, at: 5).x, y: 150))
        try await harness.settle()
        #expect(session.playback.skimTime == nil)
    }

    @Test func arrowsMoveThePlayheadNotTheSelectedClip() async throws {
        let session = try session()
        defer { session.end() }
        let piece = session.run.pieces[0]
        session.selectedPieceID = piece.id
        let harness = EventHarness(MotionDesignView(session: session), size: CGSize(width: 1100, height: 600))
        try await harness.settle()

        harness.key(code: 124, characters: "\u{F703}")
        try await harness.settle()
        #expect(abs(session.playhead - (2 + session.timeline.frameDuration.seconds)) < 1e-6)
        #expect(session.run.pieces[0].span == piece.span)
        #expect(session.selectedPieceID == piece.id)
    }

    @Test func commandZUndoesAndShiftCommandZRedoes() async throws {
        let session = try session()
        defer { session.end() }
        let opened = session.run
        session.addMarker(toPiece: session.run.pieces[0].id, atTime: 4)
        let marked = session.run
        let harness = EventHarness(MotionDesignView(session: session), size: CGSize(width: 1100, height: 600))
        try await harness.settle()

        harness.key(code: 6, characters: "z", flags: .command)
        try await harness.settle()
        #expect(session.run == opened)
        harness.key(code: 6, characters: "z", flags: [.command, .shift])
        try await harness.settle()
        #expect(session.run == marked)
    }

    /// Dragging in empty space picks the points it reaches round, and moves
    /// nothing; dragging one of them then moves both.
    @Test func aLassoPicksPointsAndTheyMoveTogether() async throws {
        let session = try session()
        defer { session.end() }
        let piece = session.run.pieces[0].id
        // This test moves the footage with its points; locked cuts on a
        // whole-source clip would instead stop at its footage limits.
        let a = try #require(session.addMarker(toPiece: piece, atTime: 3))
        let b = try #require(session.addMarker(toPiece: piece, atTime: 5))
        let before = session.run
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()

        let from = CGPoint(x: onLine(session, at: 2.5).x, y: onLine(session, at: 6).y - 4)
        let to = CGPoint(x: onLine(session, at: 5.5).x, y: onLine(session, at: 2).y + 4)
        try await harness.press(at: from, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(250)
        #expect(session.pickedPointIDs == [a, b])
        #expect(session.run == before)

        let grab = onLine(session, at: 3)
        try await harness.press(at: grab, dragTo: CGPoint(x: grab.x + 20, y: grab.y))
        harness.mouse(.leftMouseUp, at: CGPoint(x: grab.x + 20, y: grab.y))
        try await harness.settle(250)
        func time(_ id: UUID) -> Double {
            session.run.piece(holdingPoint: id).map { session.run.pieces[$0.piece].map.points[$0.point].time.seconds } ?? .nan
        }
        let moved = 20 * session.secondsPerPoint
        #expect(abs(time(a) - (3 + moved)) <= 2 * session.secondsPerPoint)
        #expect(abs(time(b) - (5 + moved)) <= 2 * session.secondsPerPoint)
        #expect(session.pickedPointIDs == [a, b])
    }




    @Test func clicksToggleLocksCommandPicksAndLockedDragsExplain() async throws {
        let session = try session()
        defer { session.end() }
        let marker = try #require(session.addMarker(toPiece: session.run.pieces[0].id, atTime: 4))
        session.setEase(.linear, ofPoint: marker)
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()
        let at = onLine(session, at: 4)
        try await harness.click(at: at)
        #expect(session.selectedPoint?.locked == true)
        try await harness.click(at: at)
        #expect(session.selectedPoint?.locked == false)
        try await harness.click(at: at, flags: .command)
        #expect(session.pickedPointIDs.isEmpty)
        #expect(session.run.pieces[0].map.points[1].locked == false)
        try await harness.click(at: at)
        let before = session.run
        let to = CGPoint(x: at.x + 40, y: at.y)
        try await harness.press(at: at, dragTo: to)
        harness.mouse(.leftMouseUp, at: to)
        try await harness.settle(250)
        #expect(session.run == before)
        #expect(session.notice == MotionDesignSession.lockedMarkerNotice)
        #expect(!session.isDragging)
    }

    @Test func optionDragPullsAnInteriorHandleEvenWhenLocked() async throws {
        let session = try session()
        defer { session.end() }
        let marker = try #require(session.addMarker(toPiece: session.run.pieces[0].id, atTime: 4))
        session.setEase(.linear, ofPoint: marker)
        session.setLocked(true, ofPoint: marker)
        let harness = EventHarness(MotionDesignLanes(session: session), size: Self.size)
        try await harness.settle()
        let at = onLine(session, at: 4)
        harness.mouse(.leftMouseDown, at: at, flags: .option)
        try await harness.settle()
        for step in 1...8 {
            harness.mouse(.leftMouseDragged, at: CGPoint(x: at.x + CGFloat(step * 4), y: at.y - CGFloat(step)), flags: .option)
            try await harness.settle(30)
        }
        harness.mouse(.leftMouseUp, at: CGPoint(x: at.x + 32, y: at.y - 8), flags: .option)
        try await harness.settle(250)
        #expect(session.selectedPoint?.locked == true)
        #expect(session.selectedPoint?.time == CMTime(value: 4, timescale: 1))
        #expect(session.selectedPoint?.easeOut != nil)
    }

    @Test func lLocksAndUnlocksPickedMarkers() async throws {
        let session = try session()
        defer { session.end() }
        let marker = try #require(session.addMarker(toPiece: session.run.pieces[0].id, atTime: 4))
        let size = CGSize(width: 1070, height: 400)
        let harness = EventHarness(MotionDesignView(session: session), size: size)
        try await harness.settle()
        harness.key(code: 37, characters: "l")
        try await harness.settle()
        #expect(session.selectedPoint?.id == marker && session.selectedPoint?.locked == true)
        harness.key(code: 37, characters: "l")
        try await harness.settle()
        #expect(session.selectedPoint?.locked == false)
    }
}
}
