import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

@Suite struct FrameTimecodeTests {
    @Test func framesReadAsATimecode() {
        #expect(FrameTimecode.text(0, frameRate: 24) == "0:00")
        #expect(FrameTimecode.text(36, frameRate: 24) == "1:12")
        #expect(FrameTimecode.text(-3, frameRate: 24) == "\u{2212}0:03")
        #expect(FrameTimecode.text((12 * 60 + 5) * 30, frameRate: 29.97) == "12:05:00")
    }

    @Test func aTimecodeIsReadAsItsFrames() {
        #expect(FrameTimecode.frames("1:12", frameRate: 24) == 36)
        #expect(FrameTimecode.frames(" 12:05:00 ", frameRate: 29.97) == (12 * 60 + 5) * 30)
        #expect(FrameTimecode.frames("1:00:00:01", frameRate: 24) == 86_401)
        #expect(FrameTimecode.frames("1;12", frameRate: 24) == 36)
        #expect(FrameTimecode.frames(":12", frameRate: 24) == 12)
        #expect(FrameTimecode.frames("0:48", frameRate: 24) == 48)
        #expect(FrameTimecode.frames("\u{2212}0:03", frameRate: 24) == -3)
        #expect(FrameTimecode.frames("-0:03", frameRate: 24) == -3)
    }

    @Test func aNumberOrASumIsFrames() {
        #expect(FrameTimecode.frames("36", frameRate: 24) == 36)
        #expect(FrameTimecode.frames("24*3", frameRate: 24) == 72)
    }

    /// Fields left out or run over, and amounts with their units, each to
    /// the frame it names.
    @Test(arguments: [
        (":0", 0), ("3:", 72), (":5", 5), ("3m", 4_320), ("3m 2s", 4_368), ("3m2s", 4_368), ("20f", 20), ("48f", 48),
        ("1h", 86_400), ("1h 1f", 86_401), ("1.5s", 36), ("2 min 3 frames", 2_883), ("90s", 2_160), ("3M", 4_320), ("-2s", -48),
    ]) func amountsAreAddedUp(text: String, frames: Int) {
        #expect(FrameTimecode.frames(text, frameRate: 24) == frames)
    }

    /// At a rate with a fraction, units count as the timecode's fields do,
    /// and part of a frame goes to the nearest.
    @Test func unitsCountAsTheTimecodeDoes() {
        #expect(FrameTimecode.frames("2s", frameRate: 23.976) == 48)
        #expect(FrameTimecode.frames("3m", frameRate: 29.97) == FrameTimecode.frames("3:00:00", frameRate: 29.97))
        #expect(FrameTimecode.frames("0.51s", frameRate: 29.97) == 15)
    }

    @Test(arguments: ["3x", "m", "3m 2", "3m 2m", "1.2.3s", "3m:2", "3 cats", "s2"])
    func unitsItDoesntKnowAreRefused(text: String) {
        #expect(FrameTimecode.frames(text, frameRate: 24) == nil)
    }

    /// Where the playhead goes for a frame typed under the viewer, which
    /// then reads as what was typed, at a rate with a fraction too.
    @Test(arguments: [24, 23.976, 29.97]) func aFrameTypedIsWhereThePlayheadGoes(rate: Double) throws {
        var project = EditingProject.empty
        let t = project.rootTimelineID
        project.updateTimeline(t) { $0.frameRate = rate }
        project.addShapeLayer(.rectangle, to: t, duration: CMTime(value: 7_200, timescale: 1))
        let timeline = try #require(project.timeline(id: t))
        for (text, shown) in [("48f", "00:00:02:00"), (":0", "00:00:00:00"), ("1h", "01:00:00:00"), ("3m 2s", "00:03:02:00")] where rate == 24 || text != "48f" {
            let frame = try #require(FrameTimecode.frames(text, frameRate: rate))
            #expect(timeline.time(ofFrame: frame)?.timecode(frameRate: rate) == shown, "\(text)")
        }
        // Past the end, and before the start.
        #expect(timeline.time(ofFrame: 10_000_000) == nil)
        #expect(timeline.time(ofFrame: -1) == nil)
    }

    @Test(arguments: ["", ":", "1:2:3:4:5", "1:a", "1:-2", "abc", "1.5:00", "9999999:00", "1/0", "99999999999999999999"])
    func anythingElseIsRefused(text: String) {
        #expect(FrameTimecode.frames(text, frameRate: 24) == nil)
    }

    @Test(arguments: [23.976, 24, 25, 29.97, 60]) func whatIsWrittenReadsBack(rate: Double) {
        for frames in [0, 1, 23, 24, 59, 60, 1439, 1440, 100_000, 500_000] {
            #expect(FrameTimecode.frames(FrameTimecode.text(frames, frameRate: rate), frameRate: rate) == frames)
        }
    }
}

/// The inspector's in and out points, typed and stepped.
@Suite struct TrimPointTests {
    private let layerID = UUID(), clipID = UUID()
    private let frame = CMTime(value: 1, timescale: 24)

    private func frames(_ count: Int32) -> CMTime { CMTimeMultiply(frame, multiplier: count) }

    /// Twenty seconds of footage at 24 fps, from its frame 120 to its 216,
    /// placed ten seconds in.
    private func project(speed: Double = 100) -> EditingProject {
        var project = EditingProject.empty
        let media = MediaClip(
            name: "Shot", kind: .video, url: nil, duration: frames(480), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        project.addMedia(media)
        project.timelines[0].frameRate = 24
        var clip = TimelineClip(id: clipID, source: .media(media.id), startOffset: frames(240), trimStart: frames(120), trimEnd: frames(216))
        clip.time.speed = AnimatedValue(speed)
        project.timelines[0].layers.append(TimelineLayer(id: layerID, customName: nil, kind: .video, clips: [clip]))
        return project
    }

    private func clip(_ project: EditingProject) throws -> TimelineClip {
        try #require(project.timelines[0].layer(id: layerID)?.clips.first)
    }

    private func shown(_ project: EditingProject) throws -> [Int] {
        let clip = try clip(project)
        return TrimPoint.allCases.map { $0.frames(of: clip, in: project.timelines[0]) }
    }

    @Test func aStepIsOneFrame() throws {
        var project = project()
        let t = project.rootTimelineID
        project.stepTrimPoint(.in, of: clipID, in: t, layer: layerID, later: true)
        project.stepTrimPoint(.out, of: clipID, in: t, layer: layerID, later: false)
        #expect(try shown(project) == [121, 215])
        #expect(try clip(project).startOffset == frames(241))
        #expect(try clip(project).endOffset == frames(335))
        project.stepTrimPoint(.in, of: clipID, in: t, layer: layerID, later: false)
        project.stepTrimPoint(.out, of: clipID, in: t, layer: layerID, later: true)
        #expect(try shown(project) == [120, 216])
    }

    @Test func aTypedPointGoesThereAndKeepsToTheFootage() throws {
        var project = project()
        let t = project.rootTimelineID
        project.setTrimPoint(.in, of: clipID, in: t, layer: layerID, toFrame: 100)
        #expect(try shown(project) == [100, 216])
        #expect(try clip(project).startOffset == frames(220))
        project.setTrimPoint(.out, of: clipID, in: t, layer: layerID, toFrame: 9999)
        #expect(try shown(project) == [100, 480])
        project.setTrimPoint(.in, of: clipID, in: t, layer: layerID, toFrame: -50)
        #expect(try shown(project) == [0, 480])
        // Never less than a frame.
        project.setTrimPoint(.in, of: clipID, in: t, layer: layerID, toFrame: 9999)
        #expect(try shown(project) == [479, 480])
    }

    /// Backwards the clip starts at its out point, and each still moves
    /// the end it names. In used to move the start of the clip instead.
    @Test func backwardsEachMovesTheEndItNames() throws {
        var project = project(speed: -100)
        let t = project.rootTimelineID
        project.stepTrimPoint(.in, of: clipID, in: t, layer: layerID, later: true)
        #expect(try shown(project) == [121, 216])
        #expect(try clip(project).startOffset == frames(240))
        #expect(try clip(project).endOffset == frames(335))
        project.setTrimPoint(.out, of: clipID, in: t, layer: layerID, toFrame: 200)
        #expect(try shown(project) == [121, 200])
        #expect(try clip(project).startOffset == frames(256))
        #expect(try clip(project).endOffset == frames(335))
    }

    /// A step is of the timeline's frames, so it always moves the edge.
    @Test func aRetimedClipStepsByTheTimelinesFrames() throws {
        var fast = project(speed: 200)
        fast.stepTrimPoint(.in, of: clipID, in: fast.rootTimelineID, layer: layerID, later: true)
        #expect(try shown(fast) == [122, 216])
        #expect(try clip(fast).startOffset == frames(241))
        var slow = project(speed: 50)
        slow.stepTrimPoint(.out, of: clipID, in: slow.rootTimelineID, layer: layerID, later: false)
        let end = try clip(slow).endOffset
        #expect(end == frames(240 + 192 - 1))
    }

    /// Return in a field opened and left as it was changes nothing, even
    /// where the point is between two frames.
    @Test func enteringWhatIsShownMovesNothing() throws {
        var project = project()
        let t = project.rootTimelineID
        project.timelines[0].layers[project.timelines[0].layers.count - 1].clips[0].trimStart = CMTime(value: 1205, timescale: 240)
        let before = try clip(project)
        project.setTrimPoint(.in, of: clipID, in: t, layer: layerID, toFrame: try shown(project)[0])
        #expect(try clip(project) == before)
    }
}
