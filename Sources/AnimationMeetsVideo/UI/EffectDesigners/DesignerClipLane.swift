import SwiftUI

/// The clip a designer works on, in the row of its timeline under the loop
/// bar, with the clips either side of it on its layer faded, so that what
/// comes before and after it shows. With no clips there it is an empty lane
/// of dots, as an empty track is drawn. Each has its render bar along the
/// bottom while some of it is still to be rendered, as on the timeline.
struct DesignerClipLane: View {
    let project: EditingProject
    let timeline: Timeline
    /// The clips worked on.
    let clips: Set<UUID>
    let viewport: TimelineViewport

    static let height: CGFloat = 22
    /// How much of a neighbor shows.
    static let fade = 0.35

    /// A clip that shows, and whether it is worked on.
    struct Shown: Equatable, Identifiable {
        var clip: TimelineClip
        var isWorkedOn: Bool
        var id: UUID { clip.id }
    }

    /// What of the layers of `clips` is within `seconds`, in time order.
    static func shown(_ clips: Set<UUID>, in timeline: Timeline, within seconds: ClosedRange<Double>) -> [Shown] {
        timeline.layers.filter { layer in layer.clips.contains { clips.contains($0.id) } }
            .flatMap(\.clips)
            .filter { $0.endOffset.seconds > seconds.lowerBound && $0.startOffset.seconds < seconds.upperBound }
            .sorted { $0.startOffset < $1.startOffset }
            .map { Shown(clip: $0, isWorkedOn: clips.contains($0.id)) }
    }

    var body: some View {
        let shown = Self.shown(clips, in: timeline, within: viewport.visibleSeconds)
        ZStack(alignment: .topLeading) {
            Design.Surface.sunken.color
            // The one worked on over the ones that overlap it.
            ForEach(shown.sorted { !$0.isWorkedOn && $1.isWorkedOn }) { chip($0) }
        }
        .frame(width: viewport.width, height: Self.height, alignment: .topLeading)
        .clipped()
        .accessibilityHidden(true)
    }

    private func chip(_ shown: Shown) -> some View {
        let clip = shown.clip
        // No wider than what shows, so that a name stays in sight.
        let from = max(viewport.x(atSeconds: clip.startOffset.seconds), -Design.Radius.chip)
        let to = min(viewport.x(atSeconds: clip.endOffset.seconds), viewport.width + Design.Radius.chip)
        return DesignerClipChip(project: project, timeline: timeline, clip: clip)
            .frame(width: max(2, to - from), height: Self.height - 4)
            .opacity(shown.isWorkedOn ? 1 : Self.fade)
            .offset(x: from, y: 2)
    }
}

/// A clip in a designer's row: its name in its color, with its render bar
/// along the bottom while some of it is still to be rendered.
struct DesignerClipChip: View {
    let project: EditingProject
    let timeline: Timeline
    let clip: TimelineClip

    var body: some View {
        let tone = clip.color.map(Design.color) ?? Design.ClipTone.of(project.resolvedInfo(for: clip), streams: clip.streams).color
        let shape = RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
        shape
            .fill(Design.clipFill(tone, selected: false))
            .overlay { shape.strokeBorder(tone.opacity(0.85), lineWidth: 1) }
            .overlay(alignment: .leading) {
                Text(project.clipName(clip.id, in: timeline.id))
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.ink(on: clip.color, selected: false, over: .rail))
                    .lineLimit(1)
                    .padding(.horizontal, Design.Space.close)
            }
            .overlay(alignment: .bottom) { ClipRenderBar(clipID: clip.id) }
            .clipShape(shape)
    }
}
