import CoreMedia
import SwiftUI

/// The viewer: the picture, its notices, and the transport under it.
///
/// Nothing in this body reads the player's time, which changes 30 times a
/// second while playing; reading it here would rebuild the whole panel,
/// menus and overlays included, on every tick. The two things that show
/// the time are views of their own (`ViewerPicture`, `ViewerTimecode`),
/// so only they follow it.
struct ViewerPanel: View {
    let playback: PlaybackModel
    let hasContent: Bool
    let frameSize: CGSize
    let frameRate: Double
    let buildError: String?
    /// Which files are missing, shown at the foot of the picture while
    /// their clips play as gaps.
    var offlineNotice: String?
    /// A slipped clip's first and last frames, shown over the picture.
    let trimPreview: TrimPreviewModel
    /// Says the picture isn't the finished timeline, with a way back
    /// (Show Up to Here).
    var banner: String?
    var onClearBanner: () -> Void = {}
    /// What the viewer's handles edit (see `ViewerCanvas`); nil in a viewer
    /// that edits nothing.
    var handles: ViewerHandlesSource?
    /// Moves the playhead, for a time typed under the picture.
    var onSeek: ((CMTime) -> Void)?
    /// A clip skimmed in the browser, shown in place of the timeline;
    /// absent in windows without a browser.
    @Environment(BrowserSkim.self) private var skim: BrowserSkim?
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// Whether the tape scrubber can play here; absent where there is
    /// none to offer.
    @Environment(TapeScrubber.self) private var tapeScrubber: TapeScrubber?
    /// The viewer's zoom and place, its own (see `ViewerFraming`). Read
    /// only by the views that show it, so a pinch or a scroll doesn't
    /// rebuild the panel.
    @State private var framing = ViewerFraming()

    private var isSkimming: Bool { skim?.isActive ?? false }

    private var aspectRatio: CGFloat {
        frameSize.width > 0 && frameSize.height > 0 ? frameSize.width / frameSize.height : 16.0 / 9.0
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // A dim grey, not black, so a black frame's edge stays
                // visible against what's around it.
                Design.viewerSurround
                // Always there, emptied timeline or not: the picture it shows
                // stays until a newer one replaces it, so a timeline emptied
                // and filled again (an undo) never shows black between.
                FramedPicture(playback: playback, frameRate: frameRate, frameSize: frameSize, framing: framing)
                // Over the picture, under the notices, which keep their
                // clicks.
                // It takes Space for the window: it plays from anywhere,
                // and held over the picture it is the hand.
                ViewerCanvas(
                    framing: framing, frameSize: frameSize, playback: playback, handles: handles,
                    showsOtherPicture: isSkimming || trimPreview.isActive, onPlay: togglePlay
                )
                // On black over the picture while the clip at the
                // playhead is still being copied, not its stale frame.
                ProcessingNotice(playback: playback)
                ViewerFramingChips(framing: framing)
                SubjectMaskProgress()
                // A pattern being designed starts black, with its cell drawn.
                if !hasContent, handles?.design == nil {
                    ZStack {
                        Design.viewerSurround
                        ContentUnavailableView("No clips yet", systemImage: "film",
                                               description: Text("Import media into the Clips list (⌘I), then drag a scene onto the timeline."))
                    }
                }
                if let skim, skim.isActive {
                    SkimPicture(skim: skim)
                        .padding(36)
                }
                if trimPreview.isActive {
                    TrimPreviewOverlay(model: trimPreview, frameRate: frameRate, aspectRatio: aspectRatio)
                        .padding(24)
                }
                if let banner {
                    HStack(spacing: Design.Space.close) {
                        Image(systemName: "eye")
                        Text(banner).font(Design.Typeface.bodyEmphasis)
                        Button("Show All", action: onClearBanner)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, Design.Space.step)
                    .padding(.vertical, Design.Space.tight)
                    .background(Design.statusWarning.opacity(0.92), in: Capsule())
                    .foregroundStyle(Color.black.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 10)
                }
                if let offlineNotice {
                    Label(offlineNotice, systemImage: "externaldrive.badge.exclamationmark")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textPrimary)
                        .padding(.horizontal, Design.Space.step)
                        .padding(.vertical, Design.Space.tight)
                        .beveledChip(fill: Design.statusWarning.opacity(0.28))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, Design.Space.group)
                }
                if let buildError {
                    Label(buildError, systemImage: Design.Symbol.warning)
                        .font(Design.Typeface.body)
                        .padding(Design.Space.group)
                        .background(Design.statusDanger.opacity(0.92), in: RoundedRectangle(cornerRadius: Design.Radius.panel, style: .continuous))
                        .foregroundStyle(Design.textOnColor)
                        .padding(48)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A zoomed picture stays in the well.
            .clipped()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { handles?.state.pictureFrame = $0 }

            ViewerControls(
                playback: playback, hasContent: hasContent, frameRate: frameRate, handles: handles,
                tape: tapeScrubber.map { (playback, $0.isMainTimeline) }, skim: skim, onPlay: { _ = togglePlay() },
                onGo: handles.flatMap { handles in onSeek.map { seek in { handles.go(toFrame: $0, by: seek) } } }
            )
            .padding(.horizontal, Design.Space.rail)
            .padding(.vertical, Design.Space.close)
            .rail(.raised)
        }
        // The View menu's zoom and tools act on the viewer in the window
        // with the keys.
        .focusedSceneValue(\.viewerActions, ViewerActions(framing: framing, guides: handles.map(GuideActions.init), canvas: handles?.state))
        // Skimming takes the viewer, so the timeline stops playing; where
        // its playhead was is kept.
        .onChange(of: isSkimming) { _, skimming in
            if skimming, playback.isPlaying { playback.togglePlayback() }
        }
    }

    /// Plays or pauses the skimmed clip while one is skimmed, or the clip
    /// picked in the browser while it is the active panel, else the
    /// timeline; false with nothing to play.
    private func togglePlay() -> Bool {
        if let skim, skim.isActive || (activePanel?.current == .browser && skim.skimKeyboardClip()) {
            skim.togglePlay()
            return true
        }
        guard hasContent else { return false }
        playback.togglePlayback()
        return true
    }
}

/// The skimmed clip in the viewer, over the timeline's picture, with its
/// name and the time skimmed to. A view of its own, since the time changes
/// with every move of the pointer.
private struct SkimPicture: View {
    let skim: BrowserSkim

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
        .accessibilityElement()
        .accessibilityLabel("Viewer, skimming \(target?.name ?? "")")
        .accessibilityValue(time)
        .accessibilityAddTraits(.isImage)
    }
}
