import CoreMedia
import SwiftUI

/// The music's beats over a graph, as on the timeline
/// (`BeatMarkerOverlay`): ticks on the time row, where there is one, and
/// faint lines down through the plot.
struct GraphBeats: View {
    let hud: KeyframeGraphHUDs
    let axis: ParameterTimeAxis
    let timeline: Timeline
    let layout: KeyframeGraphLayout
    /// The time row's height, or 0 without one.
    let rulerHeight: CGFloat
    /// Where the graph starts, under the time row and the loop bar.
    let top: CGFloat

    var body: some View {
        DesignerBeats(project: hud.project, timeline: timeline) { beats in
            if !beats.isEmpty {
                Canvas { context, _ in draw(beats, in: context) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ beats: [BeatMarker], in context: GraphicsContext) {
        let plot = layout.plot
        func seconds(_ key: Double) -> Double {
            axis.timelineTime(atKey: CMTime(seconds: key, preferredTimescale: ParameterTimeAxis.timescale)).seconds
        }
        let ends = [seconds(layout.times.lowerBound), seconds(layout.times.upperBound)]
        guard let start = ends.min(), let end = ends.max(), end > start, plot.width > 0 else { return }
        let drawn = BeatMarkerOverlay.drawnMarkers(beats, pixelsPerSecond: plot.width / CGFloat(end - start))
        let first = drawn.lowerBound(of: start) { $0.time.seconds }, last = drawn.lowerBound(of: end) { $0.time.seconds }
        var plotted = context
        plotted.clip(to: Path(CGRect(x: plot.minX, y: 0, width: plot.width, height: top + plot.maxY)))
        BeatMarkerOverlay.draw(
            drawn[first..<max(first, last)], framing: hud.project.beatFraming, frameRate: timeline.frameRate, in: plotted,
            x: { layout.x(axis.keyTime(atTimeline: CMTime(seconds: $0, preferredTimescale: ParameterTimeAxis.timescale)).seconds) },
            rulerHeight: rulerHeight, height: top + plot.maxY
        )
    }
}
