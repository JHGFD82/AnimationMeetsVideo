import CoreMedia
import SwiftUI

/// The clip a designer is open on along its own stretch of the timeline
/// (`DesignerTimeRail`), under the bar of every designer of an effect.
struct DesignerTimeStrip: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey

    private static let laneHeight: CGFloat = 22
    static var height: CGFloat { DesignerRuler.height + LoopBar.height + laneHeight }

    var body: some View {
        if let clip = hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip, let timeline = hud.project.timeline(id: key.timelineID) {
            DesignerTimeRail(
                hud: hud, timeline: timeline, window: Self.window(of: clip, in: timeline),
                limits: GraphLoopBar.limits(clip: clip, timeline: timeline), markedClips: [clip.id]
            ) { viewport in
                chip(of: clip, viewport)
            }
            .frame(height: Self.height)
        }
    }

    /// The clip, with a little room either side so that its ends show.
    static func window(of clip: TimelineClip, in timeline: Timeline) -> ClosedRange<Double> {
        let start = clip.startOffset.seconds, end = max(clip.endOffset.seconds, start)
        let room = max((end - start) * 0.03, timeline.frameDuration.seconds * 2)
        return (start - room)...(end + room)
    }

    private func chip(of clip: TimelineClip, _ viewport: TimelineViewport) -> some View {
        let from = viewport.x(atSeconds: clip.startOffset.seconds), to = viewport.x(atSeconds: clip.endOffset.seconds)
        let tone = clip.color.map(Design.color) ?? Design.ClipTone.of(hud.project.resolvedInfo(for: clip), streams: clip.streams).color
        return ZStack(alignment: .topLeading) {
            Design.Surface.sunken.color
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .fill(Design.clipFill(tone, selected: false))
                .overlay { RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous).strokeBorder(tone.opacity(0.85), lineWidth: 1) }
                .overlay(alignment: .leading) {
                    Text(hud.project.clipName(key.clipID, in: key.timelineID))
                        .font(Design.Typeface.micro)
                        .foregroundStyle(Design.ink(on: clip.color, selected: false, over: .rail))
                        .lineLimit(1)
                        .padding(.horizontal, Design.Space.tight)
                }
                .frame(width: max(2, to - from), height: Self.laneHeight - 4)
                .offset(x: from, y: 2)
        }
        .accessibilityHidden(true)
    }
}
