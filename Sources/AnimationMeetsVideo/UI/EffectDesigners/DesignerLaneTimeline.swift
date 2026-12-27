import CoreMedia
import SwiftUI

/// A designer's timeline (`DesignerTimeRail`) over the keyframe lanes of its
/// settings, in the place of the effects panel's own ruler: the one timeline
/// the designer has. It has the lanes' zoom and scroll, so that a keyframe
/// is right under its time, and shows the neighbors and beats in the room
/// the lanes have either side of the clip (`LaneViewport.inset`).
struct DesignerLaneTimeline: View {
    let hud: KeyframeGraphHUDs
    let geometry: ClipLaneGeometry

    @Environment(LaneViewport.self) private var lanes

    var body: some View {
        let clip = geometry.clip, timeline = geometry.timeline
        let inset = lanes.inset, scrollX = lanes.scrollX, scale = geometry.pixelsPerSecond
        DesignerTimeRail(
            hud: hud, timeline: timeline, viewport: { Self.viewport(over: geometry, inset: inset, scrollX: scrollX, scale: scale, width: $0) },
            limits: GraphLoopBar.limits(clip: clip, timeline: timeline), markedClips: [clip.id]
        ) { _ in EmptyView() }
            .rubberBandStretch(lanes.zoomBand)
            .rubberBandScroll(lanes.scrollBand, length: lanes.viewWidth)
            .frame(height: DesignerTimeStrip.height)
            .clipped()
    }

    /// The timeline from the lanes' left edge, `inset` before their window.
    static func viewport(over geometry: ClipLaneGeometry, inset: CGFloat, scrollX: CGFloat, scale: CGFloat, width: CGFloat) -> TimelineViewport {
        TimelineViewport(
            pixelsPerSecond: scale, from: geometry.clip.startOffset.seconds + Double((scrollX - inset) / scale), of: geometry.timeline, width: width
        )
    }
}

/// The lines of the beats and markers of a designer's timeline on down
/// through the keyframe lanes under it.
struct DesignerLaneMarks: View {
    let hud: KeyframeGraphHUDs
    let geometry: ClipLaneGeometry

    @Environment(LaneViewport.self) private var lanes

    var body: some View {
        let timeline = geometry.timeline, inset = lanes.inset, scrollX = lanes.scrollX, scale = geometry.pixelsPerSecond
        DesignerBeats(project: hud.project, timeline: timeline) { beats in
            Canvas { context, size in
                let viewport = DesignerLaneTimeline.viewport(over: geometry, inset: inset, scrollX: scrollX, scale: scale, width: size.width)
                let drawn = BeatMarkerOverlay.drawnMarkers(beats, pixelsPerSecond: scale)
                BeatMarkerOverlay.draw(
                    drawn[...], framing: hud.project.beatFraming, frameRate: timeline.frameRate, in: context,
                    x: { viewport.x(atSeconds: $0) }, rulerHeight: 0, height: size.height
                )
                for marker in timeline.placedMarkers(ofClips: [geometry.clip.id]) {
                    context.fill(
                        Path(CGRect(x: viewport.x(atSeconds: marker.time.seconds) - 0.5, y: 0, width: 1, height: size.height)),
                        with: .color(Design.timelineMarker.opacity(0.4))
                    )
                }
            }
        }
        .rubberBandStretch(lanes.zoomBand)
        .rubberBandScroll(lanes.scrollBand, length: lanes.viewWidth)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// What is at the left of a designer's timeline, over the names of the
/// settings: whose settings they are, and the timeline's zoom, for hands and
/// keys that can't pinch.
struct DesignerLaneTitle: View {
    let name: String
    let detail: String

    @Environment(LaneViewport.self) private var lanes

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.tight) {
            Text(name)
                .font(Design.Typeface.groupTitle)
                .foregroundStyle(Design.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Text(detail)
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Design.Space.step)
                button("minus.magnifyingglass", "Zoom Out", "Show more of the timeline", isEnabled: lanes.zoom > 1.0001) { lanes.zoomStep(in: false) }
                button("plus.magnifyingglass", "Zoom In", "Show the timeline closer. Pinch or Option-scroll over it to zoom, and swipe to go along it.", isEnabled: lanes.zoom < lanes.maxZoom) {
                    lanes.zoomStep(in: true)
                }
                button("arrow.left.and.right", "Show Whole Clip", "Show the whole clip", isEnabled: lanes.zoom > 1.0001) { lanes.showWholeClip() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Timeline zoom")
            .accessibilityAction(named: "Scroll the Timeline Later") { lanes.scrollStep(later: true) }
            .accessibilityAction(named: "Scroll the Timeline Earlier") { lanes.scrollStep(later: false) }
        }
        .padding(.leading, Design.Space.step)
        .padding(.trailing, Design.Space.tight)
        .padding(.vertical, Design.Space.close)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func button(_ symbol: String, _ name: String, _ help: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.icon)
            .disabled(!isEnabled)
            .help(help)
            .accessibilityLabel(name)
    }
}
