import AVFoundation
import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@MainActor
@Suite(.serialized) struct MotionDesignSessionTests {
    /// The mean of a picture's middle pixel's channels, 0 to 1.
    private static func brightness(of image: CGImage) -> Double {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return Double(Int(pixel[0]) + Int(pixel[1]) + Int(pixel[2])) / (3 * 255)
    }

    /// The layer's clips that weren't opened are its neighbours, however the
    /// run moves; another layer's aren't.
    @Test func neighboursAreTheLayersOtherClips() throws {
        var project = EditingProject.empty
        func clip(at seconds: Int64) -> TimelineClip {
            TimelineClip(source: .adjustment, startOffset: CMTime(value: seconds, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 2, timescale: 1))
        }
        let before = clip(at: 0), opened = clip(at: 3), after = clip(at: 6)
        project.timelines[0].layers = [
            TimelineLayer(customName: nil, kind: .video, clips: [clip(at: 0)]),
            TimelineLayer(customName: nil, kind: .video, clips: [before, opened, after]),
        ]
        let run = try MotionRun.opening([opened.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        #expect(session.neighbours.map(\.id) == [before.id, after.id])
        session.beginDrag()
        session.dragPiece(opened.id, by: CMTime(value: 1, timescale: 2))
        session.endDrag("Move Clip")
        #expect(session.neighbours.map(\.id) == [before.id, after.id])
    }

    /// A loop region drawn in the designer is undone by its own Undo, in
    /// turn with its edits, and by the editor's once it has closed.
    @Test func aLoopRegionIsUndoneInTurn() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: main, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        // Each registration a step, with no events to tell them apart.
        session.undoManager.groupsByEvent = false
        let editor = UndoManager()
        editor.groupsByEvent = false
        var isOpen = true
        let loop = PlaybackLoop(player: AVPlayer())
        loop.shared = LoopRegions()
        loop.show(nil, duration: CMTime(value: 10, timescale: 1), frameDuration: CMTime(value: 1, timescale: 24), timelineID: main)
        loop.undoPlaces = {
            (isOpen ? [LoopUndo(manager: session.undoManager, stepAdded: session.noteOtherStep)] : []) + [LoopUndo(manager: editor)]
        }
        #expect(!session.canUndo)
        let region = LoopRegion(start: CMTime(value: 1, timescale: 1), end: CMTime(value: 3, timescale: 1))
        loop.draw(region)
        #expect(session.canUndo)
        session.undoManager.beginUndoGrouping()
        session.beginDrag()
        session.dragPiece(clip.id, by: CMTime(value: 1, timescale: 1))
        session.endDrag("Move Clip")
        session.undoManager.endUndoGrouping()

        session.undo()
        #expect(loop.region == region && session.canRedo)
        session.undo()
        #expect(loop.region == nil && !session.canUndo)
        session.redo()
        #expect(loop.region == region && !editor.canUndo)

        isOpen = false
        loop.undoPlacesChanged()
        #expect(loop.region == region && editor.undoActionName == "Set Loop Region")
        editor.undo()
        #expect(loop.region == nil)
    }

    @Test func editsReachTheProjectAsTheyAreMade() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        var live = project
        session.onDraftChange = { $0(&live) }
        func placed() -> TimelineClip? { live.clipAndLayer(clip.id, in: project.rootTimelineID)?.clip }

        // A move, every step of a drag included.
        session.beginDrag()
        session.dragPiece(clip.id, by: CMTime(value: 1, timescale: 2))
        #expect(placed()?.startOffset == CMTime(value: 5, timescale: 2))
        session.dragPiece(clip.id, by: CMTime(value: 1, timescale: 1))
        #expect(placed()?.startOffset == CMTime(value: 3, timescale: 1))
        session.endDrag("Move Clip")

        // A marker moved after a hit retimes the clip: 1 s of footage over
        // 2 s, so 50% (with a third point, speed keyframes).
        let pinned = session.addMarker(toPiece: clip.id, atTime: 4)
        session.setLocked(true, ofPoint: try #require(pinned))
        let added = session.addMarker(toPiece: clip.id, atTime: 5)
        let marker = try #require(added)
        session.setEase(.linear, ofPoint: marker)
        session.perform("Move Point") { $0.movePoint(marker, to: CMTime(value: 6, timescale: 1)) }
        let retimed = try #require(placed())
        #expect(abs(retimed.timelineTime(forSourceTime: CMTime(value: 2, timescale: 1)).seconds - 6) < 1e-4)
        #expect(retimed.startOffset == CMTime(value: 3, timescale: 1))
        #expect(retimed.trimEnd == clip.trimEnd)

        // Undoing in the panel puts the project back too.
        while session.undoManager.canUndo { session.undoManager.undo() }
        #expect(placed() == clip)
    }

    @Test func editsMadeElsewhereStayThroughRetimingAndCancel() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        let other = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 1, timescale: 1))
        project.timelines[0].layers = [
            TimelineLayer(customName: nil, kind: .video, clips: [clip]),
            TimelineLayer(customName: nil, kind: .video, clips: [other]),
        ]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        var live = project
        session.onDraftChange = { $0(&live) }
        func placed(_ id: UUID) -> TimelineClip? { live.clipAndLayer(id, in: project.rootTimelineID)?.clip }

        // Edits elsewhere while the panel is open: a clip of another layer
        // moved, the project renamed, and the designed clip's blending.
        live.editClip(other.id, in: project.rootTimelineID) { $0.startOffset = CMTime(value: 7, timescale: 1) }
        live.name = "Renamed"
        live.editClip(clip.id, in: project.rootTimelineID) { $0.time.frameBlending = .blend }

        session.perform("Move Clip") { $0.movePiece(clip.id, by: CMTime(value: 1, timescale: 1)) }
        #expect(placed(clip.id)?.startOffset == CMTime(value: 3, timescale: 1))
        #expect(placed(clip.id)?.time.frameBlending == .blend)
        #expect(placed(other.id)?.startOffset == CMTime(value: 7, timescale: 1))
        #expect(live.name == "Renamed")

        // Cancel puts back the clip's timing alone.
        session.writeOpened(into: &live)
        #expect(placed(clip.id)?.startOffset == clip.startOffset)
        #expect(placed(clip.id)?.time.speed == clip.time.speed)
        #expect(placed(clip.id)?.time.frameBlending == .blend)
        #expect(placed(other.id)?.startOffset == CMTime(value: 7, timescale: 1))
        #expect(live.name == "Renamed")
    }

    @Test func edgeKeyframesAreThereOnOpeningAndGoWithTheDraft() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        var live = project
        session.onDraftChange = { $0(&live) }
        func placed() -> TimelineClip? { live.clipAndLayer(clip.id, in: project.rootTimelineID)?.clip }

        // A clip with no points opens with both, without handles, and
        // changes nothing until one is pulled out.
        let map = session.run.pieces[0].map
        #expect(map.points.count == 2)
        #expect(map.points.first?.easeOut == nil && map.points.last?.easeIn == nil)
        #expect(!session.isChanged)

        session.select(point: session.run.pieces[0].map.points[0].id)
        session.setEase(.easeOut, ofPoint: session.selectedPointID!)
        let eased = try #require(placed())
        #expect(eased.time.speed.isAnimated)
        #expect(eased.time.design?.startEase == .easy && eased.time.design?.endEase == nil)
        // Its edges stay where they were.
        #expect(abs(eased.startOffset.seconds - 2) < 1e-4 && abs(eased.endOffset.seconds - 6) < 1e-4)

        // Reopened on it, the handle is still there; what was there when it
        // opened is what Cancel puts back.
        var saved = project
        saved.timelines[0].layers[0].clips[0] = eased
        let again = try MotionRun.opening([clip.id], in: saved.rootTimelineID, of: saved).get()
        #expect(again.pieces[0].map.points.first?.easeOut == .easy)
        let reopened = MotionDesignSession(run: again, project: saved, playback: PlaybackModel())
        defer { reopened.end() }
        reopened.select(point: reopened.run.pieces[0].map.points[0].id)
        reopened.deleteSelected()
        #expect(reopened.run.pieces[0].map.points.first?.easeOut == nil)
        #expect(reopened.project.clipAndLayer(clip.id, in: saved.rootTimelineID)?.clip.time.design?.startEase == .easy)
    }

    @Test func aDragDraggedBackToWhereItBeganChangesNothing() throws {
        // A shot with a neighbour 1 s after it.
        var project = EditingProject.empty
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: seconds(4))
        let next = TimelineClip(source: .adjustment, startOffset: seconds(5), trimStart: .zero, trimEnd: seconds(2))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip, next])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        let pinned = session.addMarker(toPiece: clip.id, atTime: 1)
        session.setLocked(true, ofPoint: try #require(pinned))
        let added = session.addMarker(toPiece: clip.id, atTime: 2)
        let marker = try #require(added)
        let before = session.run

        // Slowed to 25%, the shot runs into its neighbour and is cut there;
        // dragged back, it has all its footage again, and nothing changed.
        session.beginDrag()
        session.dragEdit { $0.movePoint(marker, to: seconds(5)) }
        #expect(session.run.pieces[0].map.trimEnd == seconds(4))
        session.dragEdit { $0.movePoint(marker, to: seconds(2)) }
        session.endDrag("Move Point")
        #expect(session.run == before)
    }

    @Test func zoomingOrScrollingPastAnEdgeStretchesInstead() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 10, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        session.viewWidth = 800

        // Out past the whole window (the clip's 10 s and a second either
        // side, across 800 points).
        session.zoom(by: 0.01, aboutX: 400)
        #expect(abs(session.secondsPerPoint - session.farthestZoom) < 1e-12)
        #expect(abs(session.farthestZoom - 12.0 / 800) < 1e-9)
        #expect(session.zoomBand.scale < 1)
        // In past a frame 80 points wide.
        session.zoomBand.release()
        session.zoom(by: 10_000, aboutX: 400, pinching: true)
        #expect(abs(session.secondsPerPoint - session.closestZoom) < 1e-12)
        #expect(session.zoomBand.scale > 1)
        session.endPinch()
        #expect(session.zoomBand.settle == .lifted)

        // Before the window's start, the lanes slide on instead.
        session.zoomBand.release()
        session.fit()
        session.scroll(byPoints: -10_000)
        #expect(session.visibleStart == 1)
        #expect(session.scrollBand.offset(length: 800) > 0)
    }

    @Test func theWindowIsTheRunAndFollowsItsMoves() throws {
        // A long song under a 4 s clip at 20 s.
        var project = EditingProject.empty
        let song = MediaClip(name: "Song", kind: .audio, url: nil, duration: CMTime(value: 180, timescale: 1), frameRate: 0, colorSpace: .rec709, codecName: "AAC")
        project.addMedia(song)
        let music = TimelineClip(source: .media(song.id), startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 180, timescale: 1))
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 20, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [
            TimelineLayer(customName: nil, kind: .video, clips: [clip]),
            TimelineLayer(customName: nil, kind: .music, clips: [music]),
        ]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        session.viewWidth = 800

        // The clip with half a second either side, not the whole song.
        #expect(session.window.start == 19.5)
        #expect(session.window.end == 24.5)
        session.zoom(by: 0.01, aboutX: 400)
        let shown = Double(session.viewWidth) * session.secondsPerPoint
        #expect(abs(shown - 5) < 1e-9)
        session.seek(to: 100)
        #expect(session.playhead == 24.5)

        // Moving the clip later takes the window along.
        session.perform("Move Clip") { $0.movePiece(clip.id, by: CMTime(value: 2, timescale: 1)) }
        #expect(session.window.start == 19.5)
        #expect(abs(session.window.end - 26.5) < 1e-6)
    }

    @Test func aMovedClipSnapsByEitherEdge() throws {
        // A clip at 2 s to 6 s, and another left out at 8 s.
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        let other = TimelineClip(source: .adjustment, startOffset: CMTime(value: 8, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip, other])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }

        // Its end comes within a tenth of a second of the other's start.
        session.beginDrag()
        session.dragPiece(clip.id, by: CMTime(seconds: 1.95, preferredTimescale: 600), snapTolerance: 0.1)
        #expect(session.run.pieces[0].span.start == CMTime(value: 4, timescale: 1))
        #expect(session.dragSnapTime == 8)
        // Its start near where it began, the playhead.
        session.dragPiece(clip.id, by: CMTime(seconds: 0.07, preferredTimescale: 600), snapTolerance: 0.1)
        #expect(session.run.pieces[0].span.start == CMTime(value: 2, timescale: 1))
        // Off, it lands where it was dragged, on a frame.
        session.snaps = false
        session.dragPiece(clip.id, by: CMTime(seconds: 1.95, preferredTimescale: 600), snapTolerance: 0.1)
        #expect(abs(session.run.pieces[0].span.start.seconds - (2 + 47.0 / 24)) < 1e-9)
        session.endDrag("Move Clip")
        #expect(session.dragSnapTime == nil)
    }

    /// Beats give points and clips the frame a clip snapped to them on the
    /// timeline takes, by the project's setting, not the nearest.
    @Test func beatsSnapToTheFramesTheyGoOn() throws {
        let frame = 1.0 / 24
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: CMTime(value: 2, timescale: 1), trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        var song = MediaClip(
            name: "Song.wav", kind: .audio, url: URL(fileURLWithPath: "/dev/null"), duration: CMTime(value: 20, timescale: 1), frameRate: 24,
            colorSpace: .rec709, codecName: "PCM"
        )
        song.hasAudio = true
        // 70% and 90% into their frames.
        let beats = [72.7, 96.9].map { MappedBeat(time: CMTime(seconds: $0 * frame, preferredTimescale: 240_000), position: 1) }
        song.beatMap = BeatMap(sections: [
            BeatSection(kind: .consistent, start: .zero, end: CMTime(value: 20, timescale: 1), isConfirmed: true, beats: beats),
        ])
        project.clips.append(song)
        project.putOnMusicLayer([song.id])
        for (threshold, expected) in [(0.8, [72.0, 97]), (0.5, [73, 97]), (1, [72, 96])] {
            project.beatFraming = BeatFraming(threshold: threshold)
            let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
            let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
            defer { session.end() }
            session.showsBeats = true
            session.snaps = true
            for (beat, lands) in zip(beats, expected) {
                let snapped = session.snapped(beat.time.seconds, tolerance: 0.01)
                let landed = try #require(snapped)
                #expect(abs(landed - lands * frame) < 1e-9, "threshold \(threshold)")
            }
        }
    }

    @Test func undoAndRedoStepThroughTheDraft() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        #expect(!session.canUndo && !session.canRedo)

        let opened = session.run
        session.addMarker(toPiece: clip.id, atTime: 1)
        let marked = session.run
        #expect(session.canUndo && !session.canRedo)
        #expect(session.undoTitle == "Undo Add Marker")

        session.undo()
        #expect(session.run == opened)
        #expect(!session.canUndo && session.canRedo)
        #expect(session.redoTitle == "Redo Add Marker")

        session.redo()
        #expect(session.run == marked)
        #expect(session.canUndo && !session.canRedo)

        // Not during a drag, whose start the undo would land under.
        session.beginDrag()
        #expect(!session.canUndo)
        session.undo()
        #expect(session.run == marked)
        session.endDrag("Move Point")
        #expect(session.canUndo)
    }

    @Test func severalPointsArePickedMovedAndRemovedTogether() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 8, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        let a = try #require(session.addMarker(toPiece: clip.id, atTime: 2))
        let b = try #require(session.addMarker(toPiece: clip.id, atTime: 4))
        let c = try #require(session.addMarker(toPiece: clip.id, atTime: 6))
        func time(_ id: UUID) -> Double? {
            session.run.piece(holdingPoint: id).map { session.run.pieces[$0.piece].map.points[$0.point].time.seconds }
        }

        // Shift-click picks the run from the last clicked; Command-click
        // takes one out.
        session.select(point: a)
        session.click(point: c, .extend)
        #expect(session.pickedPointIDs == [a, b, c])
        #expect(session.selectedPointID == nil)
        session.click(point: b, .toggle)
        #expect(session.pickedPointIDs == [a, c])

        // A nudge moves them all, in one step.
        let frame = session.run.frameDuration.seconds
        session.nudgeSelected(byFrames: 1)
        #expect(time(a).map { abs($0 - (2 + frame)) < 1e-4 } == true)
        #expect(time(c).map { abs($0 - (6 + frame)) < 1e-4 } == true)
        #expect(time(b) == 4)

        session.deleteSelected()
        #expect(time(a) == nil && time(c) == nil)
        #expect(time(b) == 4)
        #expect(session.pickedPoints.isEmpty)
    }

    @Test func clickingLocksAndUndoWritesTheLockBackToTheProject() throws {
        var project = EditingProject.empty
        let clip = TimelineClip(source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: CMTime(value: 4, timescale: 1))
        project.timelines[0].layers = [TimelineLayer(customName: nil, kind: .video, clips: [clip])]
        let run = try MotionRun.opening([clip.id], in: project.rootTimelineID, of: project).get()
        let session = MotionDesignSession(run: run, project: project, playback: PlaybackModel())
        defer { session.end() }
        var live = project
        session.onDraftChange = { $0(&live) }
        let edge = run.pieces[0].map.points[0].id
        session.click(point: edge, .toggle)
        #expect(session.selectedPoint?.locked == false)
        session.click(point: edge, .only)
        #expect(session.selectedPoint?.locked == true)
        #expect(session.isChanged)
        #expect(live.clipAndLayer(clip.id, in: project.rootTimelineID)?.clip.time.design?.points.first?.locked == true)
        let held = session.run
        session.nudgeSelected(byFrames: 1)
        session.deleteSelected()
        #expect(session.run == held)
        #expect(session.notice == MotionDesignSession.lockedMarkerNotice)
        session.undo()
        #expect(session.selectedPoint?.locked == false)
        #expect(live.clipAndLayer(clip.id, in: project.rootTimelineID)?.clip.time.design == nil)
        session.redo()
        #expect(session.selectedPoint?.locked == true)
        session.click(point: edge, .only)
        #expect(session.selectedPoint?.locked == false)
    }
}
