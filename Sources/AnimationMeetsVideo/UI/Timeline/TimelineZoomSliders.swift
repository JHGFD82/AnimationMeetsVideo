import SwiftUI

/// The two zoom sliders in the timeline's header: time across, and the
/// height of the shown areas' layers. Both are even in ratio, so each step
/// zooms by the same factor.
struct TimelineZoomSliders: View {
    /// 0 fits the whole timeline; 1 is the closest zoom.
    @Binding var horizontal: Double
    /// Whether there is time to zoom, which a pattern of one frame has none
    /// of.
    var zoomsTime = true
    /// 0 is the shortest layers; 1 the tallest.
    @Binding var vertical: Double
    /// Whether the layer height slider is being dragged: true as a drag
    /// starts, false as it ends.
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: Design.Space.step) {
            if zoomsTime {
                ZoomSlider(
                    fraction: $horizontal, label: "Time zoom",
                    help: "Zoom time about the playhead (pinch, Option-scroll, - and =)"
                )
            }
            ZoomSlider(
                fraction: $vertical, label: "Layer height", axis: .vertical,
                help: "Layer height in every shown area (pinch up and down, or Option-pinch)",
                onEditingChanged: onEditingChanged
            )
        }
    }
}

/// A timeline's zoom sliders, their time binding made in this body rather
/// than the header's. The binding reads the zoom and the scroll, and
/// SwiftUI reads a binding as it compares the views it is handed to, so
/// made in the header it built the whole header again on every scroll step.
struct TimelineHeaderZoomSliders: View {
    let timeline: TimelineView
    let vertical: Binding<Double>
    let onEditingChanged: (Bool) -> Void

    var body: some View {
        TimelineZoomSliders(
            horizontal: timeline.zoomFractionBinding, zoomsTime: !timeline.timeline.isOnePicture, vertical: vertical, onEditingChanged: onEditingChanged
        )
    }
}
