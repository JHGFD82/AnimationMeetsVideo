import CoreMedia
import SwiftUI

/// The effects of the selected clip, to the right of the viewer where the
/// inspector goes, and replacing it while open: the clip's stack, framed by the rows that are pinned in place. Each control
/// has a lane of keyframes beside it, on a ruler and playhead that span the
/// clip; a button in the title hides the lanes, leaving the controls the
/// panel's whole width.
struct EffectsPanel: View {
    @Binding var project: EditingProject
    let timelineID: UUID
    let selection: TimelineSelection?
    /// Where the playhead is parked. Not read as this body is built, so a
    /// step of it redraws only what shows it: the animated rows, the lane
    /// line, an EQ graph and the thumbnails' request (`playheadTime` is for
    /// actions).
    let playhead: PlayheadState
    let state: EffectsPanelState
    let onSeek: (CMTime) -> Void
    let onSelectTransition: (TransitionEdge) -> Void
    /// Selects a transition and shows its settings, which are in the
    /// inspector; nil where there is none beside the panel.
    var onEditTransition: ((TransitionEdge) -> Void)?
    /// The player, which the playhead line follows while it plays; the
    /// rest of the panel stays at the parked playhead, so playing redraws
    /// only the line. Nil leaves the line parked.
    var playback: PlaybackModel?
    /// The effect a designer shows alone: a Combined Mask, with its parts.
    /// The panel then has the designer's one timeline over its lanes
    /// (`DesignerLaneTimeline`), which always show.
    var onlyEffect: UUID?
    /// The assets' scene scores, read as an iteration's length is set, so a
    /// longer one stops at a cut.
    var sceneTracks: () -> [UUID: ChangeScoreTrack]

    init(
        project: Binding<EditingProject>, timelineID: UUID, selection: TimelineSelection?, playhead: PlayheadState,
        state: EffectsPanelState, onSeek: @escaping (CMTime) -> Void, onSelectTransition: @escaping (TransitionEdge) -> Void,
        playback: PlaybackModel? = nil, onlyEffect: UUID? = nil, controlWidth: CGFloat = EffectsPanelMetrics.labelWidth,
        sceneTracks: @escaping () -> [UUID: ChangeScoreTrack] = { [:] },
        onEditTransition: ((TransitionEdge) -> Void)? = nil
    ) {
        _project = project
        self.timelineID = timelineID
        self.selection = selection
        self.playhead = playhead
        self.state = state
        self.onSeek = onSeek
        self.onSelectTransition = onSelectTransition
        self.playback = playback
        self.onlyEffect = onlyEffect
        // The least width of the control column: more in a designer with
        // room for it, for a gradient and its colors.
        _lanes = State(initialValue: LaneViewport(leastLabelWidth: controlWidth, isInDesigner: onlyEffect != nil))
        self.sceneTracks = sceneTracks
        self.onEditTransition = onEditTransition
    }

    /// A panel with the playhead parked at `playheadTime`.
    init(
        project: Binding<EditingProject>, timelineID: UUID, selection: TimelineSelection?, playheadTime: CMTime,
        state: EffectsPanelState, onSeek: @escaping (CMTime) -> Void, onSelectTransition: @escaping (TransitionEdge) -> Void,
        playback: PlaybackModel? = nil
    ) {
        self.init(
            project: project, timelineID: timelineID, selection: selection, playhead: PlayheadState(time: playheadTime),
            state: state, onSeek: onSeek, onSelectTransition: onSelectTransition, playback: playback
        )
    }

    var playheadTime: CMTime { playhead.time }

    /// The project's state, read for a linked row's other axis during a
    /// drag held to one side of it (see `heldControl`).
    @Environment(ProjectState.self) var projectState: ProjectState?
    /// Whose maker of subject mattes a Subject Mask's section reports on.
    @Environment(RenderScheduler.self) var renderer: RenderScheduler?
    @Environment(\.musicView) var musicView
    @Environment(\.projectHistory) var history
    /// The surface's graph editor panels.
    @Environment(KeyframeGraphHUDs.self) var graphs: KeyframeGraphHUDs?
    /// The window's view state, which keeps which parameters each clip has
    /// in the timeline's rows (docs/parameter-rows.md).
    @Environment(\.timelineViewMemory) var viewMemory
    /// Whether each row shows its keyframe lane, with the ruler and
    /// playhead over them. Kept between launches.
    @AppStorage(Preferences.effectsPanelShowsKeyframeLanes) private var keepsKeyframeLanes = true
    var showsKeyframeLanes: Bool { onlyEffect != nil || keepsKeyframeLanes }
    @State var renamingEffectID: UUID?
    /// The clip whose speed was last refused for crossing zero, until its
    /// speed is next edited.
    @State var speedBlockedClipID: UUID?
    /// Effects being saved as a preset (nil for the whole stack), while the
    /// name is asked for.
    @State private var presetSave: PresetSave?
    /// Where the stack's rows are, for drops on it, and the line showing
    /// where a drag over it would go.
    @State var stackLayout = EffectStackLayout()
    @State var stackScroller = EdgeAutoScroll()
    /// Scrolls the lanes with a lasso or a keyframe held at an edge of them.
    @State var laneScroll = TimelineAutoScroll()
    /// The control column's width and the lanes' zoom and scroll.
    @State var lanes: LaneViewport
    @State private var dropLine: CGFloat?
    /// A lasso being dragged across the lanes, in window coordinates.
    @State var keyframeLasso: KeyframeLasso?
    /// Where the stack's scroll view is, in window coordinates, for telling
    /// where a press in the lanes lands.
    @State var stackFrame: CGRect = .zero
    /// The editor's active panel, which has the keys. Read as a key comes
    /// in, not while drawing, so becoming active doesn't redraw the stack.
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// The row an arrow key went to, to scroll to.
    @State private var pendingScroll: UUID?
    @State private var presetName = ""
    @State private var presetError: String?
    /// The clip after each of its effects, at the playhead.
    @State var thumbnails: [UUID: CGImage] = [:]
    /// The EQ shown larger in a sheet.
    @State var expandedEqualizer: ExpandedEqualizer?

    struct ExpandedEqualizer: Identifiable {
        var clipID: UUID
        var effectID: UUID
        var id: UUID { effectID }
    }

    /// What a Save as Preset is saving.
    private struct PresetSave: Identifiable {
        let id = UUID()
        var clipID: UUID
        var effectIDs: Set<UUID>?
        var suggestedName: String
    }

    var timeline: Timeline? { project.timeline(id: timelineID) }

    /// The clip the panel shows: the one selected, or of the clips picked
    /// together, the one leading them (`EffectsPanelState.pickedClips`).
    var selectedClip: TimelineClip? {
        guard let id = shownClipID else { return nil }
        return project.clipAndLayer(id, in: timelineID)?.clip
    }

    private var shownClipID: UUID? {
        if let selection { return selection.timelineID == timelineID ? selection.timelineClipID : nil }
        guard let picked = state.pickedClips, picked.timelineID == timelineID else { return nil }
        return picked.lead
    }

    /// The clips picked together besides the one shown, which its edits
    /// go to as well; none with one clip selected. Clips open in the
    /// motion designer are left out: nothing else may change them.
    var otherPickedClips: Set<UUID> {
        guard selection == nil, let picked = state.pickedClips, picked.timelineID == timelineID else { return [] }
        return picked.ids.subtracting([picked.lead]).subtracting(projectState?.lockedClipIDs ?? [])
    }

    /// Whether the shown clip is open in the motion designer, which alone
    /// may change it meanwhile.
    private var isLocked: Bool {
        guard let id = shownClipID else { return false }
        return projectState?.lockedClipIDs.contains(id) == true
    }

    var body: some View {
        // Tab goes from value to value within this panel.
        panelContent.numericFieldTabOrder()
    }

    @ViewBuilder private var panelContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let clip = selectedClip, let timeline {
                stack(of: clip, in: timeline)
                    .lockedForMotionDesigner(isLocked)
            } else {
                ContentUnavailableView(
                    "No clip selected",
                    systemImage: "square.dashed",
                    description: Text("Select a clip on the timeline to see its effects.")
                )
                .frame(maxHeight: .infinity)
                .sunken(.sunken)
            }
        }
        .panelSurface(.base)
        // Over the lanes while a keyframe on them is dragged.
        .dragTimecodeReadout(frameRate: timeline?.frameRate ?? 0)
        // A clip open in the motion designer takes no key or Edit command
        // here; its controls are disabled under a note saying why.
        .background(KeyPressMonitor { isLocked ? false : handleKey($0) })
        .focusedSceneValueUnlessDrafting(\.effectsEditActions, isLocked ? nil : editActions)
        .alert("Save as Preset", isPresented: $presetSave.isPresent) {
            TextField("Name", text: $presetName)
            Button("Save", action: savePreset)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Presets are shared by every project and appear in the browser.")
        }
        .messageAlert("The Preset Wasn't Saved", message: $presetError)
        .sheet(item: $expandedEqualizer) { item in
            expandedEqualizerSheet(item)
        }
        .onChange(of: selection) { _, selection in
            state.selectionChanged(to: selection)
            renamingEffectID = nil
        }
        .onChange(of: shownClipID) { _, _ in
            if selection == nil { state.clear() }
        }
        // Refreshed when the playhead stops, or the stack changes.
        .background { ThumbnailLoader(playhead: playhead, request: thumbnailRequest(at:), load: loadThumbnails) }
    }

    /// Asks for the thumbnails when the playhead moves, which this body
    /// doesn't follow.
    private struct ThumbnailLoader: View {
        let playhead: PlayheadState
        let request: (CMTime) -> ThumbnailRequest?
        let load: (ThumbnailRequest?) async -> Void

        var body: some View {
            let current = request(playhead.time)
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .task(id: current) { await load(current) }
        }
    }

    private func loadThumbnails(_ request: ThumbnailRequest?) async {
        guard let request else {
            thumbnails = [:]
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let snapshot = project
        let images = await EffectThumbnails.render(
            project: snapshot, timelineID: timelineID, clipID: request.clipID, at: request.time, copies: renderer?.viewerCopies.index
        )
        guard !Task.isCancelled else { return }
        thumbnails = images
    }

    /// What the thumbnails are drawn from; they are drawn again when it
    /// changes.
    private struct ThumbnailRequest: Equatable {
        var clipID: UUID
        var effects: [Effect]
        var anchorPoint: AnimatedValue<Vector2>
        var time: CMTime
    }

    private func thumbnailRequest(at time: CMTime) -> ThumbnailRequest? {
        guard let clip = selectedClip, let timeline, project.hasEffectStack(clip), !clip.effects.isEmpty else { return nil }
        return ThumbnailRequest(clipID: clip.id, effects: clip.effects, anchorPoint: clip.anchorPoint, time: timeline.snappedToFrame(time))
    }

    // MARK: Stack

    private func stack(of clip: TimelineClip, in timeline: Timeline) -> some View {
        GeometryReader { proxy in
            let laneWidth = max(80, proxy.size.width - lanes.labelWidth - 2 * lanes.inset)
            // The clip, with room after it for the next clip's first frame.
            // With what it plays under transitions, but for a designer on
            // the picture, whose playhead stays on the clip itself.
            let played = onlyEffect == nil ? project.playedClip(id: clip.id, in: timelineID) ?? clip : clip
            let clipWidth = ClipLaneGeometry.clipWidth(of: played, in: timeline, window: laneWidth)
            let geometry = ClipLaneGeometry(
                clip: played, timeline: timeline, width: clipWidth * lanes.zoom, trimmed: played == clip ? nil : clip
            )
            // One frame at its widest is as close as the lanes zoom.
            let fitPixelsPerSecond = clipWidth / CGFloat(geometry.duration)
            let fit = LaneFit(
                panelWidth: proxy.size.width, width: laneWidth, clipWidth: clipWidth, frameWidth: fitPixelsPerSecond * CGFloat(timeline.frameDuration.seconds),
                maxZoom: CGFloat(max(timeline.frameRate, 1)) * TimelineViewport.maximumFrameWidth / fitPixelsPerSecond
            )
            let layer = project.clipAndLayer(clip.id, in: timelineID)?.layer
            let context = RowContext(
                clip: clip, timeline: timeline, layer: layer ?? TimelineLayer(clips: []),
                geometry: geometry, playhead: playhead
            )
            let _ = registerKeyframeClipboard()

            // From the left: with scroll bars always shown the list is wider
            // than the panel by one, and centered over it the ruler would be
            // half of that beside the lanes.
            VStack(alignment: .leading, spacing: 0) {
                if let picked = state.pickedClips, selection == nil {
                    PickedClipsBanner(count: picked.ids.count, shownName: project.clipName(clip.id, in: timelineID))
                }
                if let onlyEffect, let graphs {
                    designerTimeline(of: onlyEffect, geometry, hud: graphs)
                } else {
                    rulerRow(context)
                }
                ScrollViewReader { scroller in ScrollView {
                    rows(context)
                        // No further than it takes, and at once, since a key
                        // may be held down.
                        .onChange(of: pendingScroll) { _, row in
                            guard let row else { return }
                            scroller.scrollTo(row)
                            pendingScroll = nil
                        }
                        .background(alignment: .topLeading) { if showsKeyframeLanes { nextFrameShade(context) } }
                        .overlay(alignment: .topLeading) { if showsKeyframeLanes { playheadLine(context) } }
                        .overlay(alignment: .topLeading) {
                            if let dropLine {
                                InsertionLine().offset(y: dropLine - 3.5)
                            }
                        }
                        .coordinateSpace(.named(EffectStackLayout.space))
                        .edgeAutoScroll(stackScroller)
                        .onDrop(of: [.url], delegate: EffectStackDropDelegate(
                            clip: clip, layout: stackLayout, scroller: stackScroller,
                            onMark: { line in if line != dropLine { dropLine = line } },
                            onDrop: { target, payload, copy in
                                activePanel?.current = .sidePanel
                                dropOnStack(target, payload, copy: copy)
                            }
                        ))
                } }
                // Behind the lanes, beside the settings: still while they
                // scroll.
                .background {
                    if onlyEffect != nil, let graphs {
                        DesignerBackdrop(art: graphs.effectDesign?.kind.backdrop ?? .maskDesigner).padding(.leading, lanes.labelWidth)
                    }
                }
                .sunken(.sunken)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    stackFrame = frame
                    lanes.stackFrame = frame
                }
                .background { if showsKeyframeLanes { keyframeLassoMonitor } }
                .overlay { keyframeLassoOverlay }
            }
            .environment(lanes)
            .environment(laneScroll)
            .environment(state.keyframes)
            .onAppear {
                laneScroll.scrollBy = { [lanes] in lanes.scrollWithin($0) }
                laneScroll.trackSpan = { [lanes] in lanes.column }
            }
            .onDisappear { endKeyframeLassoScroll() }
            .onPreferenceChange(ControlColumnWidthKey.self) { width in
                lanes.labelWidth = max(lanes.labelWidth, width.rounded(.up))
            }
            .onChange(of: fit, initial: true) { _, fit in
                lanes.panelWidth = fit.panelWidth
                lanes.fit(width: fit.width, clipWidth: fit.clipWidth, frameWidth: fit.frameWidth, maxZoom: fit.maxZoom)
            }
            .onChange(of: clip.id) { _, _ in
                lanes.reset()
                state.keyframes.clear()
            }
            .background(alignment: .topLeading) { laneInput(width: laneWidth) }
            .rubberBandSettling(Bindable(lanes).zoomBand)
            .rubberBandSettling(Bindable(lanes).scrollBand)
        }
    }

    /// The one timeline of the designer this is in, over its lanes.
    private func designerTimeline(of effectID: UUID, _ geometry: ClipLaneGeometry, hud: KeyframeGraphHUDs) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                DesignerLaneTitle(
                    name: geometry.clip.effect(id: effectID)?.displayName ?? "Settings", detail: project.clipName(geometry.clip.id, in: timelineID)
                )
                .frame(width: lanes.labelWidth, alignment: .leading)
                .overlay(alignment: .trailing) { Groove(axis: .vertical) }
                DesignerLaneTimeline(hud: hud, geometry: geometry)
            }
            .frame(height: DesignerTimeStrip.height)
            .background(Design.Surface.raised.color)
            Groove(axis: .horizontal)
        }
    }

    /// The ruler over the lanes, with the stack's title at its left.
    private func rulerRow(_ c: RowContext) -> some View {
        let timeline = c.timeline, geometry = c.geometry
        return HStack(spacing: 0) {
            Text("Stack")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .padding(.leading, 8)
                .frame(width: lanes.labelWidth, alignment: .leading)
            if showsKeyframeLanes {
                LaneWindow {
                    PanelRuler(geometry: geometry, onSeek: onSeek)
                }
                .overlay(alignment: .leading) {
                    PlayheadReader(playhead: playhead) { _ in
                        LanePlayhead(playback: playback, parked: c.frameTime(animated: true), geometry: geometry, hasHead: true)
                    }
                }
                .padding(.horizontal, lanes.inset)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Effect lanes ruler")
                .accessibilityValue("Playhead \(timeline.snappedToFrame(playhead.time).compactTimecode(frameRate: timeline.frameRate))\(timeline.snappedToFrame(playhead.time) == geometry.clip.endOffset ? ", on the frame after the clip" : ""), zoom \(Int((lanes.zoom * 100).rounded())) percent")
                .accessibilityAdjustableAction { direction in
                    let step = Timeline.frameDuration(for: timeline.frameRate)
                    let now = timeline.snappedToFrame(playhead.time)
                    onSeek(direction == .increment ? CMTimeAdd(now, step) : CMTimeSubtract(now, step))
                }
                .accessibilityAction(named: "Zoom the lanes in") { lanes.zoomStep(in: true) }
                .accessibilityAction(named: "Zoom the lanes out") { lanes.zoomStep(in: false) }
                .accessibilityAction(named: "Scroll the lanes later") { lanes.scrollStep(later: true) }
                .accessibilityAction(named: "Scroll the lanes earlier") { lanes.scrollStep(later: false) }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: PanelRuler.height)
        .background(Design.Surface.raised.color)
    }

    /// What the lanes are fitted to (`LaneViewport.fit`).
    private struct LaneFit: Equatable {
        var panelWidth: CGFloat
        var width: CGFloat
        var clipWidth: CGFloat
        var frameWidth: CGFloat
        var maxZoom: CGFloat
    }

    /// Pinch, Option-scroll and sideways scroll over the lanes zoom and
    /// scroll them; vertical scrolling still goes to the stack.
    @ViewBuilder
    private func laneInput(width: CGFloat) -> some View {
        if showsKeyframeLanes {
            TimelineInputMonitor(
                onMagnify: { factor, _, x, _ in lanes.zoom(by: factor, aboutX: x, pinching: true) },
                onScroll: { deltaX, deltaY, flags, x, phase in
                    if flags.contains(.option) {
                        lanes.zoom(by: exp(deltaY * 0.01), aboutX: x, pinching: false)
                        return true
                    }
                    // Also without movement, so a lift lets go of the edge.
                    lanes.scroll(byPoints: deltaX, phase: phase)
                    return false
                },
                onMagnifyEnded: { lanes.endPinch() }
            )
            .frame(width: width)
            .padding(.leading, lanes.labelWidth + lanes.inset)
        }
    }

    /// Everything the rows of the stack need to know about the clip and
    /// the moment.
    @MainActor
    struct RowContext {
        let clip: TimelineClip
        let timeline: Timeline
        /// The layer the clip is on.
        let layer: TimelineLayer
        let geometry: ClipLaneGeometry
        let playhead: PlayheadState

        /// The playhead on a frame, in the timeline's time, for a row that
        /// shows a value that is `animated`. Another row ignores it, and
        /// doesn't read it, or it would be redrawn with every step.
        func frameTime(animated: Bool) -> CMTime {
            animated ? timeline.snappedToFrame(playhead.time) : .zero
        }

        /// The clip's source time at the playhead, held inside the clip, on
        /// the same terms.
        func sourceNow(animated: Bool) -> CMTime {
            animated ? geometry.clampedSource(atTimeline: frameTime(animated: true)) : .zero
        }

        /// The playhead as a row acts, read then rather than when it was
        /// drawn: the rows in a `StackRow` aren't redrawn as it moves.
        var now: (frameTime: CMTime, sourceNow: CMTime) {
            let frame = timeline.snappedToFrame(playhead.actionTime)
            return (frame, geometry.clampedSource(atTimeline: frame))
        }
    }

    @ViewBuilder
    private func rows(_ c: RowContext) -> some View {
        if let onlyEffect {
            VStack(spacing: 0) {
                if let effect = c.clip.effect(id: onlyEffect) { effectRows(effect, c) }
            }
        } else {
            allRows(c)
        }
    }

    @ViewBuilder
    private func allRows(_ c: RowContext) -> some View {
        let clip = c.clip
        VStack(spacing: 0) {
            // A shape or text clip's drawing is what the clip is, so it
            // heads the panel, pinned, rather than sitting in its stack.
            ForEach(clip.drawingEffects) { effect in
                effectRows(effect, c, isDrawing: true)
            }
            if case .timeline = clip.source, clip.patternPlacement == nil {
                labelled(
                    PinnedRow(title: "Pass Through", systemImage: "square.stack.3d.down.right") {
                        Toggle("", isOn: Binding(
                            get: { clip.passThrough },
                            set: { value in project.editClip(clip.id, in: timelineID) { $0.passThrough = value } }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .controlSize(.small)
                    }
                    .help("Draw this timeline's layers straight into the timeline it is placed in, instead of as one picture"),
                    lane: emptyLane(c)
                )
            }
            clipRows(c) { timeRows(c) }
            if project.hasEffectStack(clip) {
                clipRows(c) { anchorRow(c) }
                let instancing = c.timeline.isPattern && c.layer.kind == .video ? clip.instancingEffect : nil
                ForEach(clip.stackEffects) { effect in
                    if effect.id == instancing { InstancingLine() }
                    effectRows(effect, c)
                }
                ForEach([TransitionEdge.leading, .trailing], id: \.self) { edge in
                    if let transition = clip.transition(at: edge) {
                        let note = project.note(for: transition, of: clip)
                        labelled(
                            PinnedRow(
                                title: "\(edge == .leading ? "Start" : "End") · \(transition.kind.name)",
                                systemImage: transition.kind.systemImage,
                                isSelected: selection?.transitionEdge == edge,
                                onSelect: { onSelectTransition(edge) }
                            ) {
                                if let onEditTransition {
                                    Button { onEditTransition(edge) } label: { Image(systemName: "slider.horizontal.3") }
                                        .buttonStyle(.icon)
                                        .help("Show this transition\u{2019}s settings in the inspector")
                                        .accessibilityLabel("Settings of the \(edge == .leading ? "start" : "end") transition, \(transition.kind.name)")
                                }
                            }
                            .opacity(note?.dims == true ? 0.5 : 1),
                            lane: emptyLane(c)
                        )
                        if let note {
                            besideLane(EffectNoteRow(note: note))
                        }
                    }
                }
            }
            clipRows(c) { shutterRows(c) }
            if project.playsAudio(clip) {
                // Sound comes after pictures: its effects, then its volume
                // and pan, in the order it is played through them.
                ForEach(clip.audioEffects) { effect in
                    effectRows(effect, c)
                }
                clipRows(c) { audioRow(.volume, c) }
                clipRows(c) { audioRow(.pan, c) }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 0, alignment: .top)
    }

    func labelled<Label: View, Lane: View>(_ label: Label, lane: Lane) -> some View {
        HStack(spacing: 0) {
            if showsKeyframeLanes {
                ControlColumn { label }
                LaneWindow { lane }
                    .padding(.horizontal, lanes.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.12))
            } else {
                label.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: EffectsPanelMetrics.rowHeight)
        .overlay(alignment: .bottom) { Rectangle().fill(Design.hairline).frame(height: 0.5) }
    }

    /// A row with nothing in the lane, such as a note: in the label column
    /// beside an empty lane, or the whole width with the lanes hidden.
    func besideLane<Content: View>(_ content: Content) -> some View {
        HStack(spacing: 0) {
            if showsKeyframeLanes {
                ControlColumn { content }
                Color.black.opacity(0.12)
            } else {
                content.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    func emptyLane(_ c: RowContext) -> some View {
        Color.clear.frame(width: c.geometry.laneWidth)
    }

    private func nextFrameShade(_ c: RowContext) -> some View {
        HStack(spacing: 0) {
            ControlColumn { Color.clear }
            LaneWindow { NextFrameShade(geometry: c.geometry) }
                .padding(.horizontal, lanes.inset)
                .background { if onlyEffect != nil, let graphs { DesignerLaneMarks(hud: graphs, geometry: c.geometry) } }
        }
    }

    private func playheadLine(_ c: RowContext) -> some View {
        PlayheadReader(playhead: playhead) { _ in
            HStack(spacing: 0) {
                ControlColumn { Color.clear.frame(height: 0) }
                LanePlayhead(playback: playback, parked: c.frameTime(animated: true), geometry: c.geometry, hasHead: false)
                    .padding(.horizontal, lanes.inset)
            }
            .modifier(BesideWideRows())
            .allowsHitTesting(false)
        }
    }

    // MARK: Editing

    /// Edits the clip's own settings; with clips picked together, its
    /// anchor point, shutter, volume and pan go to the others too
    /// (`bringClipChange`), as one edit.
    func editClip(_ id: UUID, _ change: (inout TimelineClip) -> Void) {
        let others = otherPickedClips
        guard !others.isEmpty, let before = project.clipAndLayer(id, in: timelineID)?.clip else {
            return project.editClip(id, in: timelineID, change)
        }
        var edited = project
        edited.editClip(id, in: timelineID, change)
        edited.bringClipChange(ofClip: id, from: before, toClips: others, in: timelineID)
        project = edited
    }

    /// Edits one of the clip's effects; with clips picked together, what
    /// changed goes to the matching effect of each of the others
    /// (`bringEffectChange`), as one edit.
    func editEffect(_ id: UUID, in clip: TimelineClip, _ change: (inout Effect) -> Void) {
        let others = otherPickedClips
        guard !others.isEmpty, let before = project.clipAndLayer(clip.id, in: timelineID)?.clip.effect(id: id) else {
            return project.editEffect(id, ofClip: clip.id, in: timelineID, change)
        }
        var edited = project
        edited.editEffect(id, ofClip: clip.id, in: timelineID, change)
        edited.bringEffectChange(id, ofClip: clip.id, from: before, toClips: others, in: timelineID)
        project = edited
    }

    func editControl(_ id: UUID, of effect: Effect, in clip: TimelineClip, _ change: (inout EffectControl) -> Void) {
        editEffect(effect.id, in: clip) { effect in
            if let index = effect.controlIndex(id) { change(&effect.controls[index]) }
        }
    }

    /// Adds an effect to the clip, and to the others picked with it.
    private func addEffect(_ kind: EffectKind, to clip: TimelineClip) {
        let added = project.addEffect(kind, toClips: otherPickedClips.union([clip.id]), in: timelineID)
        if let id = added[clip.id] { state.select(effect: id) }
    }

    /// Adds a Restore Lines for what a key, matte or mask cuts, and for its
    /// match on each clip picked with this one.
    func restoreLines(cutBy effect: Effect, in clip: TimelineClip) {
        var edited = project
        for other in otherPickedClips {
            guard let match = edited.clipAndLayer(other, in: timelineID)?.clip.effect(matching: effect.id, of: clip) else { continue }
            edited.restoreLines(cutBy: match.id, onClip: other, in: timelineID)
        }
        let id = edited.restoreLines(cutBy: effect.id, onClip: clip.id, in: timelineID)
        project = edited
        if let id { state.select(effect: id) }
    }

    /// Duplicates the effect, and its match on each clip picked with this
    /// one.
    func duplicate(_ effect: Effect, in clip: TimelineClip) {
        var edited = project
        for other in otherPickedClips {
            guard let match = edited.clipAndLayer(other, in: timelineID)?.clip.effect(matching: effect.id, of: clip) else { continue }
            _ = edited.duplicateEffect(match.id, ofClip: other, in: timelineID)
        }
        let id = edited.duplicateEffect(effect.id, ofClip: clip.id, in: timelineID)
        project = edited
        if let id { state.select(effect: id) }
    }

    func copy(_ effect: Effect, from clip: TimelineClip) {
        copy([effect], from: clip)
    }

    func copy(_ effects: [Effect], from clip: TimelineClip) {
        EditorClipboard.shared.copy(effects: project.bundle(ofEffects: Set(effects.map(\.id)), fromClip: clip.id, in: timelineID))
    }

    /// Pastes the copied effects below `effect`, or at the end of the
    /// stack; on the clips picked with it, at the end of theirs.
    func paste(in clip: TimelineClip, below effect: Effect?) {
        guard let bundle = EditorClipboard.shared.effects else { return }
        // Below the effect when the first copied one goes in its stack.
        let index = effect.flatMap { effect -> Int? in
            guard bundle.effects.first?.effect.kind.isAudio == effect.kind.isAudio,
                  let stack = clip.stack(holding: effect.id)
            else { return nil }
            return clip[keyPath: stack].index(of: effect.id).map { $0 + 1 }
        }
        var edited = project
        let pasted = edited.paste(bundle, ontoClip: clip.id, in: timelineID, at: index)
        for other in otherPickedClips { edited.paste(bundle, ontoClip: other, in: timelineID) }
        project = edited
        if let last = shownLast(pasted, of: clip) {
            state.select(effect: last)
        }
    }

    /// A drop on the stack (`EffectStackDropDelegate`): an effect of this
    /// clip moved to the place, or with Option copied there; a control
    /// moved within its effect; an effect or preset from the library put
    /// in at the place. What lands is selected.
    private func dropOnStack(_ target: EffectStackTarget, _ payload: ClipDropPayload, copy: Bool) {
        guard let clip = selectedClip else { return }
        switch target {
        case .effects(let isAudio, let shownIndex):
            // The drop target counts the rows shown; a shape or text
            // clip's drawing is pinned apart from the stack, so a place
            // among the rest is turned into one among all its effects.
            let index = isAudio ? shownIndex : shownIndex.map { stackIndex(forShown: $0, in: clip) }
            if let move = payload.effectMove {
                guard !clip.isDrawing(move.effectID) else { return }
                guard move.clipID == clip.id, let index, let stack = clip.stack(holding: move.effectID),
                      (stack == \TimelineClip.audioEffects) == isAudio, let from = clip[keyPath: stack].index(of: move.effectID)
                else { return }
                if copy {
                    guard let copyID = project.duplicateEffect(move.effectID, ofClip: clip.id, in: timelineID) else { return }
                    project.moveEffect(copyID, ofClip: clip.id, in: timelineID, toIndex: index)
                    state.select(effect: copyID)
                } else {
                    // Taking it out first shifts the places after it up one.
                    project.moveEffect(move.effectID, ofClip: clip.id, in: timelineID, toIndex: index > from ? index - 1 : index)
                    state.select(effect: move.effectID)
                }
            } else if let added = payload.effect {
                // One of the other stack goes at the end of its own.
                let at = added.kind.isAudio == isAudio ? index : nil
                var edited = project
                edited.addEffect(added.kind, toClips: otherPickedClips, in: timelineID)
                let id = edited.addEffect(added.kind, toClip: clip.id, in: timelineID, at: at)
                project = edited
                if let id { state.select(effect: id) }
            } else if let preset = payload.preset {
                _ = applyPreset(preset.presetID, to: clip, at: index)
            }
        case .controls(let effectID, let shownIndex):
            guard let move = payload.controlMove, move.clipID == clip.id, move.effectID == effectID,
                  let effect = clip.effect(id: effectID), let from = effect.controlIndex(move.controlID)
            else { return }
            // The drop target counts the controls shown, which leave out a
            // shape's choices: a place among them is turned into one among
            // all of the effect's controls.
            let shown = effect.controls.filter { effect.kind.panelLists($0.kind) }
            let index = shownIndex < shown.count ? effect.controlIndex(shown[shownIndex].id) ?? from : effect.controls.count
            editEffect(effectID, in: clip) { $0.moveControl(move.controlID, toIndex: index > from ? index - 1 : index) }
            state.select(effect: effectID, control: move.controlID)
        }
    }

    /// The place in `clip.effects` of the place `shown` among the effects
    /// the stack lists (`TimelineClip.stackEffects`): before the one
    /// listed there, or at the end.
    private func stackIndex(forShown shown: Int, in clip: TimelineClip) -> Int {
        let listed = clip.stackEffects
        guard shown < listed.count else { return clip.effects.count }
        return clip.effects.index(of: listed[shown].id) ?? clip.effects.count
    }

    /// The last of the pasted effects the stack shows, to select: not one
    /// of the Keyframing effects that came along with them.
    private func shownLast(_ ids: [UUID], of clip: TimelineClip) -> UUID? {
        let pasted = project.clipAndLayer(clip.id, in: timelineID)?.clip
        return ids.last { id in pasted?.effect(id: id).map { !$0.kind.isKeyframing && $0.part == nil } ?? false }
    }

    private func applyPreset(_ id: String, to clip: TimelineClip, at index: Int?) -> Bool {
        guard let preset = try? PresetStore.read(PresetStore.fileURL(id)) else { return false }
        var edited = project
        for other in otherPickedClips { edited.paste(preset.bundle, ontoClip: other, in: timelineID) }
        let pasted = edited.paste(preset.bundle, ontoClip: clip.id, in: timelineID, at: index)
        project = edited
        guard let last = shownLast(pasted, of: clip) else { return false }
        state.select(effect: last)
        return true
    }

    func askPresetName(for ids: Set<UUID>?, in clip: TimelineClip, suggesting name: String) {
        presetName = name
        presetSave = PresetSave(clipID: clip.id, effectIDs: ids, suggestedName: name)
    }

    private func savePreset() {
        guard let request = presetSave else { return }
        presetSave = nil
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let bundle = project.bundle(ofEffects: request.effectIDs, fromClip: request.clipID, in: timelineID) else { return }
        do {
            try PresetStore.save(bundle, named: name)
            NotificationCenter.default.post(name: .presetsChanged, object: nil)
        } catch {
            presetError = error.localizedDescription
        }
    }

    /// Removes the effect, and its match on each clip picked with this one.
    func delete(_ effect: Effect, from clip: TimelineClip) {
        delete([effect], from: clip)
    }

    func delete(_ effects: [Effect], from clip: TimelineClip) {
        project.removeEffects(effects.map(\.id), fromClip: clip.id, andMatchesOn: otherPickedClips, in: timelineID)
        if let selected = state.selectedEffectID, effects.contains(where: { $0.id == selected }) { state.clear() }
    }

    /// The panel's effects and their listed controls, top to bottom, which
    /// Shift-click picks a run of.
    func rowOrder(_ clip: TimelineClip) -> [UUID] {
        func rows(_ effect: Effect) -> [UUID] {
            let channel = state.shownChannel(of: effect.id)
            return [effect.id] + effect.panelSections().flatMap(\.controls).filter { !effect.isOfAnotherChannel($0, than: channel) }.map(\.id)
        }
        return clip.panelEffects.flatMap { effect in
            rows(effect) + clip.effects.everyMaskPart(of: effect.id).flatMap(rows)
        }
    }

    /// The picked effects that can be copied, in stack order: not a shape
    /// or text clip's drawing, nor a part of a mask picked with it, which
    /// goes wherever the mask does.
    func pickedEffects(of clip: TimelineClip) -> [Effect] {
        (clip.effects + clip.audioEffects).filter { effect in
            guard state.isPicked(effect.id), !clip.isDrawing(effect.id) else { return false }
            return effect.part.map { !state.isPicked($0.mask) && !($0.within.map(state.isPicked) ?? false) } ?? true
        }
    }

    /// What an item of an effect's menu acts on: the effects picked with
    /// it, or the effect alone.
    func effectsActedOn(_ effect: Effect, in clip: TimelineClip) -> [Effect] {
        guard state.picksSeveralRows, state.isPicked(effect.id) else { return [effect] }
        let picked = pickedEffects(of: clip)
        return picked.isEmpty ? [effect] : picked
    }

    /// Removes every picked effect and control, as one edit; a drawing
    /// stays, its picked controls going.
    private func deletePickedRows(in clip: TimelineClip) {
        delete(pickedEffects(of: clip), from: clip)
        for effect in clip.effects + clip.audioEffects {
            if state.isPicked(effect.id), !clip.isDrawing(effect.id) { continue }
            let controls = effect.controls.map(\.id).filter(state.isPicked)
            if !controls.isEmpty {
                editEffect(effect.id, in: clip) { effect in for id in controls { effect.removeControl(id) } }
            }
        }
        state.clear()
    }

    /// Removes the selected control, or else the selected effect; a shape
    /// or text clip's drawing stays. Several rows picked, all of them.
    private func deleteSelection(_ effect: Effect, in clip: TimelineClip) {
        if state.picksSeveralRows { return deletePickedRows(in: clip) }
        if let controlID = state.selectedControlID {
            editEffect(effect.id, in: clip) { $0.removeControl(controlID) }
            state.select(effect: effect.id)
        } else if !clip.isDrawing(effect.id) {
            delete(effect, from: clip)
        }
    }

    /// What the Edit menu does here (see `EditCommands`): with an effect
    /// selected, the commands are the effect's; Paste puts copied effects
    /// in the selected clip's stack, below the selected effect. A clip
    /// copied last is the timeline's to paste.
    private var editActions: EditMenuActions? {
        guard let clip = selectedClip else { return nil }
        let selected = state.selectedEffectID.flatMap { clip.effect(id: $0) }
        // A shape or text clip's drawing isn't an effect to cut, copy or
        // duplicate; Delete still takes one of its selected controls.
        let effect = selected.flatMap { clip.isDrawing($0.id) ? nil : $0 }
        let clipboard = EditorClipboard.shared
        let canPaste = clipboard.hasEffects && clipboard.clip == nil && (project.hasEffectStack(clip) || project.playsAudio(clip))
        // Several effects picked are cut, copied and duplicated together.
        let several = state.picksSeveralRows ? pickedEffects(of: clip) : []
        let onEffect = { (action: @escaping ([Effect]) -> Void) -> (() -> Void)? in
            if !several.isEmpty { return { action(several) } }
            return effect.map { effect in { action([effect]) } }
        }
        let keyframes = state.keyframes
        var delete: (() -> Void)? = (state.selectedControlID == nil ? effect : selected).map { effect in { deleteSelection(effect, in: clip) } }
        if !keyframes.isEmpty { delete = { _ = keyframes.deletePicked() } }
        // Keyframes picked are what Cut and Copy take, and keyframes copied
        // what Paste puts down.
        let copiesKeyframes = !keyframes.isEmpty
        let pastesKeyframes = clipboard.keyframes != nil
        return EditMenuActions(
            cut: copiesKeyframes ? { if copyPickedKeyframes(of: clip) { keyframes.deletePicked() } } : onEffect { effects in
                copy(effects, from: clip)
                self.delete(effects, from: clip)
            },
            copy: copiesKeyframes ? { _ = copyPickedKeyframes(of: clip) } : onEffect { copy($0, from: clip) },
            paste: pastesKeyframes ? { _ = pasteCopiedKeyframes(on: clip) } : canPaste ? { paste(in: clip, below: effect) } : nil,
            duplicate: onEffect { effects in for effect in effects { duplicate(effect, in: clip) } },
            delete: delete,
            state: [clip.id, effect?.id, state.selectedControlID, canPaste, state.pickedRows, keyframes.picked] as [AnyHashable?]
        )
    }

    /// Whether these are the settings of one shape in the Shape Designer,
    /// whose keys cut, copy, paste and delete whole shapes.
    private var isOfDesignedShape: Bool {
        guard let onlyEffect, let shown = selectedClip?.effect(id: onlyEffect) else { return false }
        // Text has a designer of its own too.
        return EffectKind.drawnShapes.contains(shown.kind) || shown.kind == .text && graphs?.effectDesign?.kind == .shape
    }

    /// Delete removes the selected control, or else the selected effect;
    /// Command-D duplicates the selected effect.
    private func handleKey(_ event: NSEvent) -> Bool {
        // Another panel was clicked in last: the keys are its.
        guard (activePanel?.current ?? .sidePanel) == .sidePanel else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased()
        // Command-V pastes below the selected effect, or at the end of the
        // selected clip's stack; a clip copied last is the timeline's to
        // paste, and shapes in the Shape Designer are the designer's.
        if flags == .command, key == "v", !isOfDesignedShape, let clip = selectedClip, project.hasEffectStack(clip) || project.playsAudio(clip),
           EditorClipboard.shared.hasEffects, EditorClipboard.shared.clip == nil {
            paste(in: clip, below: state.selectedEffectID.flatMap { clip.effect(id: $0) })
            return true
        }
        // Keyframes picked in the lanes are copied or cut with ⌘C and ⌘X,
        // and copied keyframes pasted at the playhead with ⌘V.
        if flags == .command, key == "c" || key == "x", let clip = selectedClip, copyPickedKeyframes(of: clip) {
            if key == "x" { state.keyframes.deletePicked() }
            return true
        }
        if flags == .command, key == "v", let clip = selectedClip, pasteCopiedKeyframes(on: clip) { return true }
        // Keyframes picked in the lanes take Delete, ← and → (ten frames
        // with Shift), and Escape lets go of them; ⌘A picks every one,
        // or the path's points with the pen over the picture.
        if [51, 117].contains(event.keyCode), flags.isEmpty, state.keyframes.deletePicked() { return true }
        if [123, 124].contains(event.keyCode), flags.isDisjoint(with: [.command, .control, .option]), !state.keyframes.isEmpty,
           !(event.window?.firstResponder is NSText) {
            let frames = (event.keyCode == 123 ? -1 : 1) * (flags.contains(.shift) ? 10 : 1)
            return state.keyframes.nudge(frames: frames)
        }
        // The arrows go through the rows, unless a control with the
        // keyboard uses them.
        if [123, 124, 125, 126].contains(event.keyCode), flags.isDisjoint(with: [.command, .control, .option]),
           !TimelineView.keepsArrowKeys(event.window?.firstResponder), let clip = selectedClip {
            let stop = event.keyCode >= 125
                ? state.step(by: event.keyCode == 125 ? 1 : -1, in: clip, extending: flags.contains(.shift))
                : state.stepAcross(opening: event.keyCode == 124, in: clip)
            pendingScroll = stop?.id
            return stop != nil
        }
        if flags == .command, key == "a", !state.isPenOverPicture(), showsKeyframeLanes, !(isOfDesignedShape && state.keyframes.isEmpty), !(event.window?.firstResponder is NSText), state.keyframes.selectAll() {
            return true
        }
        if event.keyCode == 53, flags.isEmpty, !state.keyframes.isEmpty, !ValueDragSession.isActive, !DragEscape.isActive {
            state.keyframes.clear()
            return true
        }
        if let clip = selectedClip, state.picksSeveralRows {
            let effects = pickedEffects(of: clip)
            if flags == .command, key == "c", !effects.isEmpty {
                copy(effects, from: clip)
                return true
            }
            if [51, 117].contains(event.keyCode), flags.isEmpty {
                deletePickedRows(in: clip)
                return true
            }
            if flags == .command, key == "d", !effects.isEmpty {
                for effect in effects { duplicate(effect, in: clip) }
                return true
            }
        }
        if isOfDesignedShape, state.selectedControlID == nil { return false }
        guard let clip = selectedClip, let effectID = state.selectedEffectID,
              let effect = clip.effect(id: effectID)
        else {
            return false
        }
        let isDrawing = clip.isDrawing(effect.id)
        if flags == .command, key == "c", !isDrawing {
            copy(effect, from: clip)
            return true
        }
        if [51, 117].contains(event.keyCode), flags.isEmpty {
            deleteSelection(effect, in: clip)
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "d", !isDrawing {
            duplicate(effect, in: clip)
            return true
        }
        return false
    }
}
