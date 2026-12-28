import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

private func f(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

/// The Trim tool's ripple, roll and slide in the model.
@Suite struct TrimEditsTests {
    /// Three clips of a 240-frame video that meet, 40 frames each from
    /// frame 100 of it, a gap of 20 frames, and a fourth. Another layer has
    /// a clip of its own.
    private struct Row {
        var project = EditingProject.empty
        let t: UUID
        let layer: UUID
        let a: UUID, b: UUID, c: UUID, d: UUID
        let other: UUID

        init(_ change: (inout [TimelineClip]) -> Void = { _ in }) {
            t = project.rootTimelineID
            let media = MediaClip(
                name: "Take", kind: .video, url: nil, duration: f(240), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
            )
            layer = project.importClip(media, intoTimeline: t)!.layerID
            let source = ClipSource.media(project.clips[0].id)
            var clips = [0, 40, 80, 140].map {
                TimelineClip(source: source, startOffset: f($0), trimStart: f(100), trimEnd: f(140))
            }
            change(&clips)
            (a, b, c, d) = (clips[0].id, clips[1].id, clips[2].id, clips[3].id)
            project.timelines[0].layers[0].clips = clips
            let above = TimelineClip(source: source, startOffset: f(90), trimStart: f(0), trimEnd: f(30))
            other = above.id
            project.timelines[0].layers.append(TimelineLayer(kind: .video, clips: [above]))
        }

        var clips: [TimelineClip] { project.timelines[0].layers[0].clips }
        func clip(_ id: UUID) -> TimelineClip { clips.first { $0.id == id }! }
        var starts: [CMTime] { clips.map(\.startOffset) }
        var ends: [CMTime] { clips.map(\.endOffset) }

        func resolved(_ edit: TrimEdit, _ id: UUID, _ delta: Int64) -> TrimEditResult? {
            project.resolvedTrimEdit(edit, of: id, in: t, layer: layer, by: f(delta))
        }

        mutating func apply(_ edit: TrimEdit, _ id: UUID, _ delta: Int64) {
            project.applyTrimEdit(edit, of: id, in: t, layer: layer, by: f(delta))
        }
    }

    // MARK: Ripple

    @Test func ripplingAnEndMovesWhatFollowsOnItsLayerOnly() {
        var row = Row()
        row.apply(.ripple(.trailing), row.b, 10)
        #expect(row.starts == [f(0), f(40), f(90), f(150)])
        #expect(row.ends == [f(40), f(90), f(130), f(190)])
        #expect(row.clip(row.b).trimEnd == f(150))
        #expect(row.project.timelines[0].layers[1].clips[0].startOffset == f(90))
        row.apply(.ripple(.trailing), row.b, -30)
        #expect(row.starts == [f(0), f(40), f(60), f(120)])
    }

    @Test func ripplingAStartKeepsTheClipInItsPlace() {
        var row = Row()
        row.apply(.ripple(.leading), row.b, 10)
        #expect(row.starts == [f(0), f(40), f(70), f(130)])
        #expect(row.clip(row.b).trimStart == f(110))
        #expect(row.clip(row.b).trimEnd == f(140))
        row.apply(.ripple(.leading), row.b, -20)
        #expect(row.clip(row.b).trimStart == f(90))
        #expect(row.starts == [f(0), f(40), f(90), f(150)])
    }

    @Test func aRippleStopsWhereTheFootageDoes() throws {
        let row = Row()
        let end = try #require(row.resolved(.ripple(.trailing), row.b, 500))
        #expect(end.moved == f(100))
        #expect(end.atFootageEnd == [ClipEdgeID(clipID: row.b, edge: .trailing)])
        let start = try #require(row.resolved(.ripple(.leading), row.b, -500))
        #expect(start.moved == f(-100))
        #expect(start.atFootageEnd == [ClipEdgeID(clipID: row.b, edge: .leading)])
        let short = try #require(row.resolved(.ripple(.trailing), row.b, -500))
        #expect(short.moved == f(-39))
        #expect(short.atFootageEnd.isEmpty)
    }

    @Test func aRippleSaysWhatOnlyFollows() throws {
        let row = Row()
        let result = try #require(row.resolved(.ripple(.trailing), row.a, 5))
        #expect(result.changed.map(\.id) == [row.a])
        #expect(result.following?.after == f(40))
        #expect(result.following?.by == f(5))
    }

    // MARK: Roll

    @Test func rollingACutMovesOnlyTheCut() {
        for (edge, isLater) in [(ClipEdge.trailing, false), (.leading, true)] {
            var row = Row()
            row.apply(.roll(edge), isLater ? row.b : row.a, 7)
            #expect(row.starts == [f(0), f(47), f(80), f(140)])
            #expect(row.ends == [f(47), f(80), f(120), f(180)])
            #expect(row.clip(row.a).trimEnd == f(147))
            #expect(row.clip(row.b).trimStart == f(107))
        }
    }

    @Test func aRollKeepsAFrameOfEachClipAndTheirFootage() {
        let row = Row()
        #expect(row.resolved(.roll(.trailing), row.a, 500)?.moved == f(39))
        #expect(row.resolved(.roll(.trailing), row.a, -500)?.moved == f(-39))
        // Five frames of the file before the second clip.
        let tight = Row { $0[1].trimStart = f(5); $0[1].trimEnd = f(45) }
        let result = tight.resolved(.roll(.trailing), tight.a, -30)
        #expect(result?.moved == f(-5))
        #expect(result?.atFootageEnd == [ClipEdgeID(clipID: tight.b, edge: .leading)])
    }

    @Test func thereIsNoCutToRollBesideAGap() {
        let row = Row()
        #expect(row.resolved(.roll(.trailing), row.c, 5) == nil)
        #expect(row.resolved(.roll(.leading), row.a, 5) == nil)
        #expect(row.project.refusal(of: .roll(.trailing), to: row.c, in: row.t, layer: row.layer) == nil)
    }

    // MARK: Slide

    @Test func slidingTrimsTheClipsBesideIt() {
        var row = Row()
        row.apply(.slide, row.b, 6)
        #expect(row.starts == [f(0), f(46), f(86), f(140)])
        #expect(row.ends == [f(46), f(86), f(120), f(180)])
        #expect(row.clip(row.b).trimStart == f(100))
        #expect(row.clip(row.b).trimEnd == f(140))
        #expect(row.clip(row.c).trimStart == f(106))
    }

    @Test func slidingBesideAGapGoesUpToTheNextClip() {
        let row = Row()
        #expect(row.resolved(.slide, row.c, 100)?.moved == f(20))
        // With nothing before it, the first clip can't start before zero.
        #expect(row.resolved(.slide, row.a, -10)?.moved == CMTime.zero)
        // The next clip keeps a frame.
        #expect(row.resolved(.slide, row.a, 100)?.moved == f(39))
    }

    // MARK: What they keep to

    @Test func anEditOfNothingChangesNothing() throws {
        let row = Row()
        for edit in [TrimEdit.ripple(.leading), .ripple(.trailing), .roll(.leading), .slide] {
            let result = try #require(row.resolved(edit, row.b, 0))
            #expect(result.changed.isEmpty)
            #expect(result.moved == .zero)
        }
    }

    @Test func editsLandOnFrames() {
        let row = Row()
        for edit in [TrimEdit.ripple(.leading), .ripple(.trailing), .roll(.leading), .slide] {
            let result = row.project.resolvedTrimEdit(edit, of: row.b, in: row.t, layer: row.layer, by: CMTime(value: 23, timescale: 240))
            #expect(result?.moved == f(2))
        }
    }

    @Test func atNTSCRatesCutsStayMet() {
        var row = Row()
        row.project.timelines[0].frameRate = 24000.0 / 1001
        row.project.alignToFrames(timeline: row.t)
        let frame = row.project.timelines[0].frameDuration
        for edit in [TrimEdit.ripple(.trailing), .ripple(.leading), .roll(.trailing), .slide] {
            var copy = row
            copy.project.applyTrimEdit(edit, of: row.b, in: row.t, layer: row.layer, by: CMTimeMultiply(frame, multiplier: 5))
            #expect(copy.clip(row.a).endOffset == copy.clip(row.b).startOffset)
            #expect(copy.clip(row.b).endOffset == copy.clip(row.c).startOffset)
        }
    }

    @Test(arguments: [50.0, 200, -100, -50]) func retimedClipsAreTrimmedAtTheirSpeed(speed: Double) {
        let row = Row { clips in
            clips[1].time.speed = AnimatedValue(speed)
            let length = clips[1].placedDuration
            clips[2].startOffset = CMTimeAdd(f(40), length)
            clips[3].startOffset = CMTimeAdd(clips[2].startOffset, f(60))
        }
        for edit in [TrimEdit.ripple(.trailing), .ripple(.leading), .roll(.trailing), .roll(.leading), .slide] {
            var copy = row
            copy.apply(edit, row.b, 4)
            let before = copy.clip(row.a).endOffset, start = copy.clip(row.b).startOffset
            let end = copy.clip(row.b).endOffset, next = copy.clip(row.c).startOffset
            #expect(before == start, "\(edit)")
            #expect(end == next, "\(edit)")
        }
        var rolled = row
        rolled.apply(.roll(.leading), row.b, 4)
        let was = row.clip(row.b).placedDuration, now = rolled.clip(row.b).placedDuration
        #expect(CMTimeSubtract(was, now) == f(4))
    }

    @Test func aStillsStartIsDrawnOutAsItsTrimIs() throws {
        var row = Row()
        row.project.timelines[0].layers[0].clips[1].source = .adjustment
        row.project.timelines[0].layers[0].clips[1].trimStart = .zero
        row.project.timelines[0].layers[0].clips[1].trimEnd = f(40)
        row.apply(.roll(.leading), row.b, -10)
        #expect(row.clip(row.b).startOffset == f(30))
        #expect(row.clip(row.b).trimStart == .zero)
        #expect(row.clip(row.b).trimEnd == f(50))
        row.apply(.ripple(.leading), row.b, -10)
        #expect(row.clip(row.b).startOffset == f(30))
        #expect(row.clip(row.b).trimEnd == f(60))
        #expect(row.clip(row.c).startOffset == f(90))
    }

    @Test func aLoopedClipsEdgesAreLeftToTheLoopTool() {
        let row = Row { $0[1].loop = ClipLoop(start: f(100), length: f(10)) }
        let refuses = { (edit: TrimEdit, id: UUID) in row.project.refusal(of: edit, to: id, in: row.t, layer: row.layer) != nil }
        #expect(refuses(.ripple(.trailing), row.b))
        #expect(refuses(.roll(.trailing), row.a))
        #expect(refuses(.slide, row.a))
        #expect(row.resolved(.ripple(.trailing), row.b, 5) == nil)
        // It can slide itself, and follow.
        #expect(!refuses(.slide, row.b))
        #expect(row.resolved(.slide, row.b, 5)?.moved == f(5))
        #expect(row.resolved(.ripple(.trailing), row.a, 5)?.moved == f(5))
    }

    // MARK: Transitions and scenes

    @Test func aTransitionKeepsAFrameOfSpareFootage() throws {
        // The outgoing clip has six frames past its end; the incoming none
        // before its start.
        var row = Row {
            $0[0].trimStart = f(194)
            $0[0].trimEnd = f(234)
            $0[1].trimStart = f(0)
            $0[1].trimEnd = f(40)
        }
        let placed = row.project.setTransition(.crossDissolve, at: .leading, of: row.b, in: row.t, layer: row.layer, sceneTracks: [:])
        #expect(placed)
        #expect(row.clip(row.b).transitionIn?.duration == f(6))
        let two = try #require(row.resolved(.ripple(.trailing), row.a, 2))
        #expect(two.clip(row.b)?.transitionIn?.duration == f(4))
        let far = try #require(row.resolved(.ripple(.trailing), row.a, 40))
        #expect(far.moved == f(5))
        #expect(far.clip(row.b)?.transitionIn?.duration == f(1))
        // Drawn back again, it is as it was.
        #expect(row.resolved(.ripple(.trailing), row.a, 0)?.changed.isEmpty == true)
    }

    @Test func editsKeepToTheScenes() {
        var row = Row()
        row.project.clips[0].sceneEdits.manualCuts = [f(90), f(150)]
        let moved = { (edit: TrimEdit, delta: Int64) in
            row.project.resolvedTrimEdit(edit, of: row.b, in: row.t, layer: row.layer, by: f(delta), sceneTracks: [:])?.moved
        }
        #expect(moved(.ripple(.trailing), 30) == f(10))
        #expect(moved(.ripple(.leading), -30) == f(-10))
        #expect(moved(.roll(.leading), -30) == f(-10))
        #expect(moved(.slide, 30) == f(10))
        #expect(moved(.slide, -30) == f(-10))
    }

    @Test func soundIsTrimmedBetweenFrames() throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        let media = MediaClip(
            name: "Song", kind: .audio, url: nil, duration: f(240), frameRate: 0, colorSpace: .rec709, codecName: "PCM"
        )
        let added = project.importClip(media, intoTimeline: t)
        let placed = try #require(added)
        project.updateClip(placed.clipID, in: t, layer: placed.layerID) { $0.trimEnd = f(100) }
        let result = project.resolvedTrimEdit(
            .ripple(.trailing), of: placed.clipID, in: t, layer: placed.layerID, by: CMTime(value: 100, timescale: 48_000)
        )
        #expect(result?.moved == CMTime(value: 100, timescale: 48_000))
    }

    // MARK: Undo

    @Test func eachIsNamedForUndo() {
        let row = Row()
        let name = { (edit: TrimEdit, id: UUID) -> String? in
            var after = row
            after.apply(edit, id, 5)
            return ProjectChange.step(from: row.project, to: after.project)?.name
        }
        #expect(name(.ripple(.trailing), row.b) == "Ripple Take")
        #expect(name(.ripple(.leading), row.b) == "Ripple Take")
        #expect(name(.roll(.trailing), row.a) == "Roll Cut after Take")
        #expect(name(.slide, row.b) == "Slide Take")
        // With nothing after it, a ripple is a trim.
        #expect(name(.ripple(.trailing), row.d) == "Trim End of Take")
        #expect(name(.ripple(.leading), row.d) == "Trim Start of Take")
    }
}
