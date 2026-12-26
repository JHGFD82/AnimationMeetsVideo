import SwiftUI

/// The controls of a viewer: play, the time, the tools, and how the picture
/// is shown. The same on the main viewer's rail and on the external
/// display's bar.
///
/// Where there isn't room for all of them they are collected, a step at a
/// time (`Step`), rather than squeezed: the tools into a menu, then the
/// switches and the quality into another, then what the tool can be told
/// into a popover. The time keeps its room throughout.
struct ViewerControls: View {
    /// How far the controls are collected, from the widest.
    enum Step: CaseIterable { case all, toolMenu, menus, smallest }

    let playback: PlaybackModel
    let hasContent: Bool
    let frameRate: Double
    /// What the viewer's tools edit; nil in one that edits nothing.
    var handles: ViewerHandlesSource?
    var tape: (playback: PlaybackModel, isAvailable: Bool)?
    /// A clip skimmed in this viewer, played in place of the timeline.
    var skim: BrowserSkim?
    let onPlay: () -> Void

    @AppStorage(Preferences.viewerHandles) private var showsHandles = false
    @AppStorage(Preferences.snapping) private var snapping = true
    @State private var showsOptions = false

    /// All that changes how wide the controls are.
    private struct Key: Hashable {
        var tool: ViewerTool?
        var penMode: PenState.Mode?
        var hasOutline = false
        var offersTape = false
        var quality: PreviewQuality
        var sizeForMemory: String?
    }

    private var isSkimming: Bool { skim?.isActive ?? false }

    /// The size the frames fit in memory at, when that is smaller than the
    /// quality asks for ("1/4").
    private var sizeForMemory: String? {
        playback.memoryScale < playback.level.scale ? "1/\(Int((1 / playback.memoryScale).rounded()))" : nil
    }

    private var key: Key {
        let state = handles?.state
        return Key(
            tool: state?.tool, penMode: state?.pen.mode, hasOutline: state?.trace.proposal != nil, offersTape: tape != nil,
            quality: playback.quality, sizeForMemory: sizeForMemory
        )
    }

    var body: some View {
        let memory = sizeForMemory
        HStack(spacing: Design.Space.group) {
            playButton
            ViewerTimecode(playback: playback, frameRate: frameRate)
                .layoutPriority(1)
            SteppedWidth(steps: Step.allCases, key: key, alignment: .trailing) { step, isMeasured in
                HStack(spacing: Design.Space.group) { collected(step, isMeasured: isMeasured, memory: memory) }
            }
        }
    }

    // MARK: The steps

    @ViewBuilder
    func collected(_ step: Step, isMeasured: Bool, memory: String?) -> some View {
        if let handles {
            HStack(spacing: Design.Space.close) {
                ViewerToolPicker(state: handles.state, offersTape: tape != nil, isMenu: step != .all)
                if ViewerToolOptions.has(handles.state.tool) {
                    if step == .smallest {
                        optionsButton(handles.state)
                    } else {
                        ViewerToolOptions(state: handles.state, tape: tape, isMeasured: isMeasured)
                    }
                }
            }
        }
        if step == .all || step == .toolMenu {
            if handles != nil { switches }
            previewMenu
            ViewerQualityMenu(playback: playback, sizeForMemory: memory)
        } else {
            moreMenu(memory: memory)
        }
    }

    private var playButton: some View {
        // While a clip is skimmed, Space plays it rather than the timeline.
        let playing = isSkimming ? skim?.isPlaying == true : playback.isPlaying
        return Button(action: onPlay) {
            Image(systemName: playing ? Design.Symbol.pause : Design.Symbol.play)
                .frame(width: 18)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.icon)
        // Space is the canvas's (`ViewerSpaceKey`), heard before any focused
        // view's use of it.
        .help(isSkimming ? "Play/Pause the skimmed clip (Space)" : "Play/Pause (Space)")
        .accessibilityLabel(playing ? "Pause" : "Play")
        .disabled(!hasContent && !isSkimming)
    }

    @ViewBuilder
    private var switches: some View {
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

    private var motionBlur: some View {
        Toggle("Motion Blur in Preview", isOn: Binding(
            get: { playback.motionBlurInPreview },
            set: { playback.motionBlurInPreview = $0 }
        ))
    }

    private var previewMenu: some View {
        Menu {
            motionBlur
        } label: {
            Image(systemName: Design.Symbol.viewOptions)
        }
        .menuStyle(.borderlessButton)
        // A borderless menu draws its glyph in the tint; quiet it to match
        // the other icon buttons.
        .tint(Design.textSecondary)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Preview options. Motion Blur in Preview draws clips' motion blur in the viewer; export and renders always draw it.")
        .accessibilityLabel("Preview Options")
    }

    /// The switches, the preview's options and its quality in one menu.
    private func moreMenu(memory: String?) -> some View {
        Menu {
            if handles != nil {
                Toggle("Show Handles", isOn: $showsHandles)
                Toggle("Snapping", isOn: $snapping)
                Divider()
            }
            motionBlur
            Picker("Quality", selection: Binding(get: { playback.quality }, set: { playback.quality = $0 })) {
                ForEach(PreviewQuality.allCases) { Text($0.label).tag($0) }
            }
            if let memory { Text("Drawn at \(memory) size to fit in memory") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .tint(memory == nil ? Design.textSecondary : Design.statusWarning)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Handles, snapping, and how the viewer draws the picture")
        .accessibilityLabel("Viewer Options")
    }

    private func optionsButton(_ state: ViewerCanvasState) -> some View {
        Button { showsOptions.toggle() } label: { Image(systemName: "slider.horizontal.3") }
            .buttonStyle(.icon)
            .help("\(state.tool.name)'s options")
            .accessibilityLabel("\(state.tool.name) Options")
            .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
                ViewerToolOptions(state: state, tape: tape)
                    .padding(Design.Space.group)
                    .preferredColorScheme(.dark)
            }
    }
}

/// The playhead's timecode under the picture: the one number meant to be
/// read from across the desk. A view of its own so following the time
/// rebuilds only this. It keeps its width and its one line whatever is
/// beside it.
private struct ViewerTimecode: View {
    let playback: PlaybackModel
    let frameRate: Double

    var body: some View {
        Text(playback.currentTime.timecode(frameRate: frameRate))
            .font(Design.Typeface.timecode)
            .foregroundStyle(Design.textPrimary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The viewer's quality. Auto shows the size it's drawing at while that
/// isn't full, over the room beside the menu, so nothing moves as it changes
/// in playback. The size for memory stays as it is for a timeline, and has a
/// place.
private struct ViewerQualityMenu: View {
    let playback: PlaybackModel
    let sizeForMemory: String?

    var body: some View {
        HStack(spacing: 4) {
            if let sizeForMemory {
                Text(sizeForMemory)
                    .font(Design.Typeface.numericSmall)
                    .foregroundStyle(Design.statusWarning)
                    .accessibilityLabel("Drawn at \(sizeForMemory) size to fit in memory")
            }
            picker
        }
        .help(
            sizeForMemory != nil
                ? "Viewer quality. This timeline's frames need more memory at full size than this Mac can spare, so the viewer draws them smaller."
                : "Viewer quality. Smaller sizes play complex timelines smoothly; Auto draws full size when paused and steps down only while playback can't keep up."
        )
    }

    private var picker: some View {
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
