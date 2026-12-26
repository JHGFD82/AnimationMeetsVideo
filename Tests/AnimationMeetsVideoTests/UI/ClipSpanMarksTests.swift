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
}
