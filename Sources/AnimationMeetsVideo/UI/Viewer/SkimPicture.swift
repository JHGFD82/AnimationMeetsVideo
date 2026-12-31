import SwiftUI

/// The skimmed clip in the viewer, over the timeline's picture, with its
/// name and the time skimmed to. A view of its own, since the time changes
/// with every move of the pointer.
struct SkimPicture: View {
    let skim: BrowserSkim
    /// Its name and time over it.
    var hasCaption = true

    var body: some View {
        let target = skim.target
        let rate = target?.frameRate ?? 0
        let shown = skim.shownTime
        let time = target?.isStill == true ? "" : rate > 0 ? shown.timecode(frameRate: rate) : shown.formatted
        ZStack(alignment: .bottom) {
            Color.black
            if let still = target?.clip, still.kind == .image {
                StillPreview(url: still.url)
            } else if target?.hasPictures == true {
                PlayerLayerView(player: skim.player)
            } else {
                Image(systemName: MediaKind.audio.systemImage)
                    .font(.system(size: 40))
                    .foregroundStyle(Design.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if hasCaption {
                HStack(spacing: Design.Space.close) {
                    Text(target?.name ?? "")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textPrimary)
                        .lineLimit(1)
                    if !time.isEmpty {
                        Text(time)
                            .font(Design.Typeface.numericSmall)
                            .foregroundStyle(Design.textPrimary)
                    }
                }
                .padding(.horizontal, Design.Space.step)
                .padding(.vertical, Design.Space.tight)
                .beveledChip(fill: Color.black.opacity(0.6))
                .padding(.bottom, Design.Space.group)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Viewer, skimming \(target?.name ?? "")")
        .accessibilityValue(time)
        .accessibilityAddTraits(.isImage)
    }
}

/// The scene splitter's picture on the external display while the splitter is
/// open: the frame skimmed to or played there, or its marker's. It gives way
/// to the timeline when that plays or is skimmed. A view of its own, for the
/// timeline's skimming to redraw only this.
struct SplitterPicture: View {
    let splitter: SceneSplitter
    let playback: PlaybackModel

    var body: some View {
        if splitter.isShowingPicture, !playback.isPlaying, playback.skimTime == nil {
            SkimPicture(skim: splitter.skim, hasCaption: false)
        }
    }
}
