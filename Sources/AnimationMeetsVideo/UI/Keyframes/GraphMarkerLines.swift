import CoreMedia
import SwiftUI

extension ParameterTimeAxis {
    /// The markers a graph of the parameter shows: the timeline's, its
    /// sections' and those on the parameter's own clip. In the timeline's
    /// time; another clip's would only be in the way.
    func markers(in timeline: Timeline) -> [PlacedMarker] {
        timeline.placedMarkers(ofClips: Set([(looped ?? clip)?.id].compactMap { $0 }))
    }
}

/// Lines down a graph's plot at the timeline's markers, whose flags are in
/// the time row above it. Only shown: they are moved on the timeline.
struct GraphMarkerLines: View {
    let markers: [PlacedMarker]
    let axis: ParameterTimeAxis
    let layout: KeyframeGraphLayout

    /// How far a keyframe snaps to one, as edges do on the timeline.
    private static let snapDistance = 8.0

    var body: some View {
        if !markers.isEmpty {
            Canvas { context, _ in
                let plot = layout.plot
                for marker in markers {
                    let x = layout.x(axis.keyTime(atTimeline: marker.time).seconds)
                    guard x >= plot.minX, x <= plot.maxX else { continue }
                    context.fill(Path(CGRect(x: x - 0.5, y: plot.minY, width: 1, height: plot.height)), with: .color(Design.timelineMarker.opacity(0.6)))
                }
            }
            .decorative()
        }
    }

    /// Where a keyframe dragged to `seconds` of the parameter's time goes:
    /// onto a marker near it, while the timeline's snapping is on, else
    /// onto the nearest frame.
    static func snapped(_ seconds: Double, axis: ParameterTimeAxis, timeline: Timeline, layout: KeyframeGraphLayout) -> CMTime {
        let times = Preferences.isSnapping ? axis.markers(in: timeline).map { axis.keyTime(atTimeline: $0.time).seconds } : []
        let near = times.min { abs($0 - seconds) < abs($1 - seconds) }
        guard let near, abs(near - seconds) <= snapDistance * layout.secondsPerPoint else { return axis.snapped(seconds) }
        return axis.snapped(near)
    }
}
