import CoreMedia
import SwiftUI

/// The playhead over a graph, the timeline's own (`PlayheadRail`): its head
/// on the time row, and its line down through the loop bar and the plot.
/// While the player plays it is where the player is on every display frame,
/// not every tick of `PlaybackModel.currentTime`: a graph may lay its time
/// out bent, or go round a looped clip, so one steady motion across
/// (`PlayheadRail.Following`) won't do. A view of its own, since it alone
/// follows playing.
struct GraphPlayhead: View {
    let hud: KeyframeGraphHUDs
    let axis: ParameterTimeAxis
    let layout: KeyframeGraphLayout
    /// Whether there is a time row over the graph for the head to be on.
    let hasHead: Bool
    /// Where the graph starts, under the time row and the loop bar.
    let top: CGFloat

    /// Room either side of the plot for half the head.
    private static let margin: CGFloat = 8

    var body: some View {
        let playing = hud.playback.flatMap { $0.isPlaying ? $0 : nil }, parked = hud.playhead
        SwiftUI.TimelineView(.animation(paused: playing == nil)) { _ in
            rail(at: playing.map { $0.player.currentTime() }.flatMap { $0.isNumeric ? $0 : nil } ?? parked)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func rail(at time: CMTime) -> some View {
        let plot = layout.plot, x = layout.x(axis.playheadKeyTime(atTimeline: time).seconds)
        let height = top + plot.maxY
        return PlayheadRail(
            playheadX: x - plot.minX + Self.margin,
            isPlayheadVisible: x >= plot.minX - 0.5 && x <= plot.maxX + 0.5,
            snapX: nil, height: height,
            // Off the top, with no row for it.
            headTop: hasHead ? 0 : -20
        )
        .frame(width: plot.width + Self.margin * 2, height: height)
        .offset(x: plot.minX - Self.margin)
    }
}
