import CoreMedia
import Foundation
import Testing
@testable import AnimationMeetsVideo

/// The timeline's stretch in a designer (docs/timeline.md, "In the
/// designers"): what shows, and where a click on its ruler goes.
@MainActor
@Suite struct DesignerTimeRailTests {
    private func placed() throws -> (project: EditingProject, clip: TimelineClip, timeline: Timeline) {
        let made = try ColorDesignTests.solid([0.2, 0.4, 0.6, 1], [])
        let clip = try #require(made.project.clipAndLayer(made.clipID, in: made.project.rootTimelineID)?.clip)
        return (made.project, clip, try #require(made.project.timeline(id: made.project.rootTimelineID)))
    }

    @Test func theClipShowsWithRoomEitherSide() throws {
        let (_, clip, timeline) = try placed()
        let window = DesignerTimeStrip.window(of: clip, in: timeline)
        #expect(window.lowerBound < clip.startOffset.seconds && window.upperBound > clip.endOffset.seconds)
        let viewport = TimelineViewport(showing: window, of: timeline, width: 800)
        let from = viewport.x(atSeconds: clip.startOffset.seconds), to = viewport.x(atSeconds: clip.endOffset.seconds)
        #expect(from > 0 && to < 800 && to - from > 700, "\(from) \(to)")
    }

    /// A click goes to a frame, and never past the timeline's ends, which
    /// the room either side of the clip can show.
    @Test func theRulerStaysOnTheTimeline() throws {
        let (_, clip, timeline) = try placed()
        let viewport = TimelineViewport(showing: DesignerTimeStrip.window(of: clip, in: timeline), of: timeline, width: 800)
        #expect(DesignerRuler.time(atX: 0, in: viewport, of: timeline) == .zero)
        #expect(DesignerRuler.time(atX: 5_000, in: viewport, of: timeline) <= timeline.duration)
        let middle = DesignerRuler.time(atX: 400, in: viewport, of: timeline)
        #expect(timeline.snappedToFrame(middle) == middle)
        #expect(abs(viewport.x(atSeconds: middle.seconds) - 400) <= CGFloat(timeline.frameDuration.seconds) * viewport.pixelsPerSecond)
    }

    /// The clips either side show with the one worked on, those out of sight
    /// and on other layers don't.
    @Test func theNeighborsOnItsLayerShow() throws {
        var project = EditingProject.empty
        let main = project.rootTimelineID
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let added = project.addShapeLayer(.rectangle, to: main, duration: seconds(2))
        let first = try #require(added)
        let source = try #require(project.clipBundle(first.clipID, in: main))
        let next = project.paste(source, in: main, onto: first.layerID, at: seconds(2))
        let later = project.paste(source, in: main, onto: first.layerID, at: seconds(20))
        let second = try #require(next), third = try #require(later)
        project.addShapeLayer(.star, to: main, duration: seconds(30))
        let timeline = try #require(project.timeline(id: main))

        let near = DesignerClipLane.shown([second.clipID], in: timeline, within: 1.5...4.5)
        #expect(near.map(\.id) == [first.clipID, second.clipID])
        #expect(near.map(\.isWorkedOn) == [false, true])
        #expect(DesignerClipLane.shown([second.clipID], in: timeline, within: 0...30).map(\.id) == [first.clipID, second.clipID, third.clipID])
    }

    /// Over the keyframe lanes the clip starts where the lanes do, `inset`
    /// in, and goes with their scroll, at their scale.
    @Test func theLanesTimelineLinesUpWithTheLanes() throws {
        let (_, clip, timeline) = try placed()
        let geometry = ClipLaneGeometry(clip: clip, timeline: timeline, width: 600)
        for scrollX in [0, 140] as [CGFloat] {
            let viewport = DesignerLaneTimeline.viewport(over: geometry, inset: 24, scrollX: scrollX, scale: geometry.pixelsPerSecond, width: 700)
            let from = viewport.x(atSeconds: clip.startOffset.seconds), to = viewport.x(atSeconds: clip.endOffset.seconds)
            #expect(abs(from - (24 - scrollX)) < 0.01 && abs(to - from - 600) < 0.01, "\(from) \(to)")
        }
    }

    /// The curve is over the transition's own time, with half a second
    /// either side, and a second of a long one.
    @Test func aTransitionsCurveIsOverItsTime() throws {
        let (_, _, timeline) = try placed()
        func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 600) }
        let short = TransitionSpan(start: .zero, end: seconds(1)), long = TransitionSpan(start: seconds(2), end: seconds(12))
        #expect(TransitionCurveChart.window(of: short) == -0.5...1.5)
        #expect(TransitionCurveChart.window(of: long) == 1...13)
        let viewport = TimelineViewport(showing: TransitionCurveChart.window(of: short), of: timeline, width: 800)
        let plot = TransitionCurveChart.Plot(of: short, in: viewport, height: 200, edge: .leading)
        #expect(abs(plot.rect.minX - 200) < 0.01 && abs(plot.rect.maxX - 600) < 0.01, "\(plot.rect)")
    }
}
