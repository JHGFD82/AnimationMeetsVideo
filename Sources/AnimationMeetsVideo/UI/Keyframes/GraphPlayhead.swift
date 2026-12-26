import CoreMedia
import SwiftUI

/// The playhead over a graph, the timeline's own: its head on the time row,
/// and its line down through the loop bar and the plot. A graph may lay its
/// time out bent, or go round a looped clip.
struct GraphPlayhead: View {
    let hud: KeyframeGraphHUDs
    let axis: ParameterTimeAxis
    let layout: KeyframeGraphLayout
    /// Whether there is a time row over the graph for the head to be on.
    let hasHead: Bool
    /// Where the graph starts, under the time row and the loop bar.
    let top: CGFloat

    var body: some View {
        let plot = layout.plot
        PlacedPlayheadRail(playback: hud.playback, parked: hud.playhead, width: plot.width, height: top + plot.maxY, hasHead: hasHead) {
            layout.x(axis.playheadKeyTime(atTimeline: $0).seconds) - plot.minX
        }
        .offset(x: plot.minX)
    }
}
