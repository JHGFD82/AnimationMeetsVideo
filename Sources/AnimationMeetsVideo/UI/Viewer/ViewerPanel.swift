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
    /// A clip skimmed in the browser, shown in place of the timeline;
    /// absent in windows without a browser.
    @Environment(BrowserSkim.self) private var skim: BrowserSkim?
    /// Whether the tape scrubber can play here; absent where there is
    /// none to offer.
    @Environment(TapeScrubber.self) private var tapeScrubber: TapeScrubber?
    /// The viewer's zoom and place, its own (see `ViewerFraming`). Read
    /// only by the views that show it, so a pinch or a scroll doesn't
    /// rebuild the panel.
    @State private var framing = ViewerFraming()
    @AppStorage(Preferences.viewerHandles) private var showsHandles = false
    @AppStorage(Preferences.snapping) private var snapping = true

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

            HStack(spacing: Design.Space.group) {
                // While a clip is skimmed, Space plays it rather than the
                // timeline.
                let playing = isSkimming ? skim?.isPlaying == true : playback.isPlaying
                Button {
                    _ = togglePlay()
                } label: {
                    Image(systemName: playing ? Design.Symbol.pause : Design.Symbol.play)
                        .frame(width: 18)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.icon)
                // Space is the canvas's (`ViewerSpaceKey`), heard before
                // any focused view's use of it.
                .help(isSkimming ? "Play/Pause the skimmed clip (Space)" : "Play/Pause (Space)")
                .accessibilityLabel(playing ? "Pause" : "Play")
                .disabled(!hasContent && !isSkimming)

                ViewerTimecode(playback: playback, frameRate: frameRate)
                Spacer()
                if let handles {
                    ViewerToolPicker(state: handles.state, tape: tapeScrubber.map { (playback, $0.isMainTimeline) })
                }
                if handles != nil {
                    Toggle(isOn: $showsHandles) {
                        Image(systemName: "viewfinder")
                    }
                    .toggleStyle(.icon)
                    .help("Show handles on the clip selected in the timeline (H)")
                    .accessibilityLabel("Show Handles")
                    .accessibilityValue(showsHandles ? "On" : "Off")
                    // The app's one switch for snapping, as the timeline's.
                    Toggle(isOn: $snapping) {
                        Image(systemName: Design.Symbol.snap)
                    }
                    .toggleStyle(.icon)
                    .help(snapping
                        ? "Snapping on: drags catch on the frame, other layers and guides, and edges in the timeline on each other (N). Press \u{2318} during a drag to lift it."
                        : "Snapping off (N)")
                    .accessibilityLabel("Snapping")
                    .accessibilityValue(snapping ? "On" : "Off")
                }
                Menu {
                    Toggle("Motion Blur in Preview", isOn: Binding(
                        get: { playback.motionBlurInPreview },
                        set: { playback.motionBlurInPreview = $0 }
                    ))
                } label: {
                    Image(systemName: Design.Symbol.viewOptions)
                }
                .menuStyle(.borderlessButton)
                // A borderless menu draws its glyph in the tint; quiet it
                // to match the other icon buttons.
                .tint(Design.textSecondary)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Preview options. Motion Blur in Preview draws clips' motion blur in the viewer; export and renders always draw it.")
                qualityMenu
            }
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

    /// Plays or pauses the skimmed clip while one is skimmed, else the
    /// timeline; false with neither to play.
    private func togglePlay() -> Bool {
        if let skim, skim.isActive {
            skim.togglePlay()
            return true
        }
        guard hasContent else { return false }
        playback.togglePlayback()
        return true
    }

    /// The size the frames fit in memory at, when that is smaller than the
    /// quality asks for ("1/4").
    private var sizeForMemory: String? {
        playback.memoryScale < playback.level.scale ? "1/\(Int((1 / playback.memoryScale).rounded()))" : nil
    }

    /// Auto shows the size it's drawing at while that isn't full, over the
    /// room beside the menu, so nothing moves as it changes in playback.
    /// The size for memory stays as it is for a timeline, and has a place.
    private var qualityMenu: some View {
        HStack(spacing: 4) {
            if let sizeForMemory {
                Text(sizeForMemory)
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.statusWarning)
                    .accessibilityLabel("Drawn at \(sizeForMemory) size to fit in memory")
            }
            qualityPicker
        }
        .help(
            sizeForMemory != nil
                ? "Viewer quality. This timeline's frames need more memory at full size than this Mac can spare, so the viewer draws them smaller."
                : "Viewer quality. Smaller sizes play complex timelines smoothly; Auto draws full size when paused and steps down only while playback can't keep up."
        )
    }

    private var qualityPicker: some View {
        Picker(selection: Binding(get: { playback.quality }, set: { playback.quality = $0 })) {
            ForEach(PreviewQuality.allCases) { quality in
                Text(quality.label).tag(quality)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .overlay(alignment: .leading) {
            if sizeForMemory == nil, playback.quality == .auto, playback.level != .full {
                Text(playback.level.label)
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.statusWarning)
                    .offset(x: -18)
            }
        }
    }
}

/// The playhead's timecode under the picture: the one number meant to be
/// read from across the desk. A view of its own so following the time
/// rebuilds only this.
private struct ViewerTimecode: View {
    let playback: PlaybackModel
    let frameRate: Double

    var body: some View {
        Text(playback.currentTime.timecode(frameRate: frameRate))
            .font(Design.Typeface.timecode)
            .foregroundStyle(Design.textPrimary)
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
        let time = rate > 0 ? skim.sourceTime.timecode(frameRate: rate) : skim.sourceTime.formatted
        ZStack(alignment: .bottom) {
            Color.black
            if target?.hasPictures == true {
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
                Text(time)
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.textPrimary)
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
