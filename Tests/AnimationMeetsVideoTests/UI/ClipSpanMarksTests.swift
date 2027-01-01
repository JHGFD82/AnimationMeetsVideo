import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The frame after a clip, the next clip's first, in the effects panel's
/// lanes and the graph editors.
@MainActor
@Suite struct ClipSpanMarksTests {
    private func frames(_ count: Int64) -> CMTime { CMTime(value: count, timescale: 24) }

    private func clip(_ length: Int64, at start: Int64 = 0) -> TimelineClip {
        TimelineClip(source: .adjustment, startOffset: frames(start), trimStart: .zero, trimEnd: frames(length))
    }

    private func timeline() -> Timeline {
        var timeline = EditingProject.empty.timelines[0]
        timeline.frameRate = 24
        return timeline
    }

    @Test(arguments: [12, 24 * 600]) func theLanesHaveRoomForTheClipAndTheFrameAfterIt(length: Int64) {
        let clip = clip(length, at: 48), timeline = timeline()
        let width = ClipLaneGeometry.clipWidth(of: clip, in: timeline, window: 520)
        let geometry = ClipLaneGeometry(clip: clip, timeline: timeline, width: width)
        #expect(abs(geometry.laneWidth - 520) < 0.001)
        // A frame's true width beside a short clip, still seen by a long one.
        #expect(abs(geometry.nextFrameWidth - (length == 12 ? 40 : 10)) < 0.001)
        // The clip's end is where the shade starts, and as far as the
        // ruler goes.
        #expect(abs((geometry.x(ofTimeline: clip.endOffset) ?? -1) - width) < 0.001)
        #expect(geometry.timelineTime(atX: geometry.laneWidth) == clip.endOffset)
    }

    /// The ruler's labels are the timeline's time where the playhead is
    /// drawn at that time, whenever the clip starts and at any zoom.
    @Test(arguments: [0, 30, 1001] as [Int64], [24, 24 * 90] as [Int64])
    func theRulerReadsInTheTimelinesTime(start: Int64, length: Int64) {
        let clip = clip(length, at: start), timeline = timeline()
        for zoom in [CGFloat(1), 7] {
            let geometry = ClipLaneGeometry(clip: clip, timeline: timeline, width: 500 * zoom)
            let ticks = PanelRuler.ticks(in: geometry), labelled = ticks.compactMap { tick in tick.label.map { (tick.x, $0) } }
            #expect(!labelled.isEmpty)
            for (x, time) in labelled {
                #expect(timeline.snappedToFrame(time) == time)
                #expect(geometry.x(ofTimeline: time).map { abs($0 - x) < 0.01 } == true)
                #expect(geometry.timelineTime(atX: x) == time)
            }
            #expect(zip(labelled, labelled.dropFirst()).allSatisfy { $1.0 - $0.0 >= 79.9 })
        }
    }

    @Test(arguments: [12, 24 * 600]) func theLanesScrollToTheFrameAfterTheClipAtAnyZoom(length: Int64) {
        let clip = clip(length), timeline = timeline(), viewport = LaneViewport()
        let width = ClipLaneGeometry.clipWidth(of: clip, in: timeline, window: 520)
        let frame = ClipLaneGeometry(clip: clip, timeline: timeline, width: width).pixelsPerSecond / 24
        viewport.fit(width: 520, clipWidth: width, frameWidth: frame, maxZoom: 80 / frame)
        #expect(abs(viewport.maxScrollX) < 0.001)
        #expect(abs(viewport.pastClipWidth - (520 - width + EffectsPanelMetrics.laneInset)) < 0.001)
        for zoom in [1.5, 4, 1000] {
            viewport.zoom(by: zoom, aboutX: 100)
            let geometry = ClipLaneGeometry(clip: clip, timeline: timeline, width: width * viewport.zoom)
            #expect(viewport.pastClipWidth == 0)
            viewport.scroll(byPoints: 1e9)
            #expect(abs(viewport.scrollX + 520 - geometry.laneWidth) < 0.01)
            #expect(abs(viewport.pastClipWidth - geometry.nextFrameWidth - EffectsPanelMetrics.laneInset) < 0.01)
            viewport.reset()
        }
    }

    @Test func aGraphShowsTheFrameAfterTheClipOnTheSideItPlaysTo() throws {
        var clip = clip(12)
        let frame = frames(1)
        let axis = ParameterTimeAxis(clip: clip, span: 0...0.5, frameDuration: frame)
        let next = try #require(axis.nextFrame)
        #expect(abs(next.edge - 0.5) < 1e-6 && abs(next.far - 13.0 / 24) < 1e-6)
        #expect(axis.shownSpan.contains(next.far))
        let layout = KeyframeGraphLayout(times: 0...1, values: [0...1], plot: CGRect(x: 0, y: 0, width: 480, height: 100))
        #expect(abs(layout.nextFrame(next, isReversed: false).width - 20) < 0.01)

        clip.time.speed = AnimatedValue(-100)
        let back = try #require(ParameterTimeAxis(clip: clip, span: 0...0.5, frameDuration: frame).nextFrame)
        #expect(abs(back.edge) < 1e-6 && abs(back.far + 1.0 / 24) < 1e-6)
        #expect(abs(layout.nextFrame(back, isReversed: true).width + 20) < 0.01)

        #expect(ParameterTimeAxis(clip: nil, span: 0...1, frameDuration: frame).nextFrame == nil)
    }

    /// Two clips of a shot meeting at frame 48, one way, with twelve frames
    /// of a transition before the cut and twelve after.
    private func joined(speed: Double = 100) -> (project: EditingProject, a: UUID, b: UUID) {
        var project = EditingProject.empty
        let media = MediaClip(
            name: "Shot", kind: .video, url: nil, duration: frames(400), frameRate: 24, colorSpace: .rec709, codecName: "ProRes 422"
        )
        project.addMedia(media)
        project.timelines[0].frameRate = 24
        var clips = [
            TimelineClip(source: .media(media.id), startOffset: .zero, trimStart: frames(50), trimEnd: frames(98)),
            TimelineClip(source: .media(media.id), startOffset: frames(48), trimStart: frames(200), trimEnd: frames(248)),
        ]
        for index in clips.indices { clips[index].time.speed = AnimatedValue(speed) }
        let layer = UUID()
        project.timelines[0].layers = [TimelineLayer(id: layer, customName: nil, kind: .video, clips: clips)]
        project.setTransition(.crossDissolve, at: .leading, of: clips[1].id, in: project.rootTimelineID, layer: layer)
        return (project, clips[0].id, clips[1].id)
    }

    /// What a clip plays only under a transition is in the lanes and the
    /// graph, and keyframes can be set there, either side of the cut and
    /// whichever way the clip plays.
    @Test(arguments: [100.0, -100]) func whatPlaysUnderATransitionIsShown(speed: Double) throws {
        let (project, a, b) = joined(speed: speed)
        let id = project.rootTimelineID, timeline = project.timelines[0]
        let out = try #require(project.playedClip(id: a, in: id)), into = try #require(project.playedClip(id: b, in: id))
        #expect(out.startOffset == .zero && out.endOffset == frames(60))
        #expect(into.startOffset == frames(36) && into.endOffset == frames(96))
        let own = try #require(project.clipAndLayer(b, in: id)?.clip)
        // Every frame is where it was.
        #expect(into.sourceTime(atTimelineTime: frames(60)) == own.sourceTime(atTimelineTime: frames(60)))

        let geometry = ClipLaneGeometry(clip: into, timeline: timeline, width: 600, trimmed: own)
        #expect(geometry.ownSpan == 120...600)
        #expect(geometry.underTransitions == [0...120])
        #expect(geometry.timelineTime(atX: 0) == frames(36))
        let key = geometry.clampedSource(atTimeline: frames(40))
        #expect(key == own.shownSourceTime(atTimelineTime: frames(40), frame: frames(1)))
        #expect(geometry.lane(fromSource: key) == frames(4))

        let axis = try #require(project.timeAxis(of: ParameterKey(timelineID: id, parameter: .clipVolume(clipID: b))))
        #expect(abs(axis.span.upperBound - axis.span.lowerBound - 2.5) < 1e-6)
        #expect(abs(axis.ownSpan.upperBound - axis.ownSpan.lowerBound - 2) < 1e-6)
        let under = try #require(axis.underTransitions.first)
        #expect(axis.underTransitions.count == 1)
        #expect(speed > 0 ? under.upperBound == axis.ownSpan.lowerBound : under.lowerBound == axis.ownSpan.upperBound)
        let settable = axis.settable(.clip, in: timeline)
        #expect(settable.lower <= key && key <= settable.upper)
    }

    /// No transition, no footage to spare, or a speed, which a loop repeats:
    /// the clip alone.
    @Test func withoutATransitionItIsTheClipAlone() throws {
        var (project, a, b) = joined()
        let id = project.rootTimelineID, layer = project.timelines[0].layers[0].id
        project.updateClip(b, in: id, layer: layer) { $0.setTransition(nil, at: .leading) }
        for clip in [a, b] {
            #expect(project.playedClip(id: clip, in: id) == project.clipAndLayer(clip, in: id)?.clip)
        }
        let axis = try #require(project.timeAxis(of: ParameterKey(timelineID: id, parameter: .clipVolume(clipID: b))))
        #expect(axis.underTransitions.isEmpty && axis.ownSpan == axis.span)
    }
}
