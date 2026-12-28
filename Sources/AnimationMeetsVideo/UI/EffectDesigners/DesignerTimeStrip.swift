import CoreMedia
import SwiftUI

/// The settings' place in a designer that has a list beside them, while
/// nothing in the list is picked: the timeline just where the settings have
/// it, to the right of the list and past the column of controls, and `hint`
/// under it. So letting go of what was picked moves neither the list nor
/// the timeline.
struct DesignerIdleSettings: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    /// How wide the settings' column of controls is, at least.
    let controlWidth: CGFloat
    let hint: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(hud.project.clipName(key.clipID, in: key.timelineID))
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, Design.Space.step)
                    .padding(.vertical, Design.Space.close)
                    .frame(width: controlWidth, height: DesignerTimeStrip.height, alignment: .bottomLeading)
                    .overlay(alignment: .trailing) { Groove(axis: .vertical) }
                DesignerTimeStrip(hud: hud, key: key)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: DesignerTimeStrip.height)
            .background(Design.Surface.raised.color)
            Groove(axis: .horizontal)
            Text(hint)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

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
