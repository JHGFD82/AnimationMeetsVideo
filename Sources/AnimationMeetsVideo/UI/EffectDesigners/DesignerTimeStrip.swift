import CoreMedia
import SwiftUI

/// A designer's timeline (`DesignerTimeRail`) by itself, across the card
/// under its bar: for a page with no settings, and so no keyframes, for the
/// timeline to go over (`DesignerLaneTimeline`).
struct DesignerTimeStrip: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey

    static var height: CGFloat { DesignerRuler.height + LoopBar.height + DesignerClipLane.height }

    var body: some View {
        if let clip = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip, let timeline = hud.project.timeline(id: key.timelineID) {
            DesignerTimeRail(
                hud: hud, timeline: timeline, window: Self.window(of: clip, in: timeline),
                limits: GraphLoopBar.limits(clip: clip, timeline: timeline), markedClips: [clip.id]
            ) { _ in EmptyView() }
                .frame(height: Self.height)
        }
    }

    /// The clip, with a little room either side for its neighbors.
    static func window(of clip: TimelineClip, in timeline: Timeline) -> ClosedRange<Double> {
        let start = clip.startOffset.seconds, end = max(clip.endOffset.seconds, start)
        let room = max((end - start) * 0.06, timeline.frameDuration.seconds * 2)
        return (start - room)...(end + room)
    }
}
