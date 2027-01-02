import AVFoundation
import CoreMedia
import SwiftUI

/// The viewer + inspector + timeline for a single timeline within a project.
/// Reused by both the main window and the external display's independent mode.
/// The main window puts its library to the left of the viewer, so the
/// timeline below runs the full width of the window.
struct TimelineEditorSurface<Library: View>: View {
    /// The project as it is kept. The surface shows and edits it through
    /// `shown`, with the project's music in the open timeline.
    @Binding var stored: EditingProject
    /// The timeline shown, which the surface only reads. A value rather
    /// than a binding: a binding made for each redraw of the editor, as the
    /// active timeline's is, counts as changed every time and redrew the
    /// whole surface on every edit.
    let timelineID: UUID
    /// Shows another timeline, as the header's timeline menu does.
    var selectTimeline: (UUID) -> Void = { _ in }
    @Binding var selection: TimelineSelection?
    let playback: PlaybackModel
    let analysis: AssetAnalysis
    /// Assets whose file is missing. Their clips play as gaps, and the
    /// viewer rebuilds when one comes back.
    var offlineMedia: Set<UUID> = []
    /// A clip for the timeline to zoom to and light up, from Find All.
    var clipFocus: TimelineClipFocus? = nil
    /// The project's name, at the start of the header's breadcrumb; the
    /// external display's second editor leaves it out.
    var projectName: String? = nil
    /// How much the project takes on disk, beside its name in the header.
    var projectSize: ProjectSizeLabel? = nil
    /// The window's own controls, at the right end of the header, so the
    /// project window has one bar above the viewer rather than two.
    var headerActions: AnyView? = nil
    /// The viewer's handles' state, shared with the external display; the
    /// surface keeps its own when not given one.
    var canvasState: ViewerCanvasState? = nil
    /// Through which clip each timeline is open, shared with the toolbar's
    /// export; the surface keeps its own when not given one.
    var musicUses: MusicUses? = nil
    /// The graph editors and designers, for a test to open one; the
    /// surface keeps its own when not given one.
    var sharedGraphs: KeyframeGraphHUDs? = nil
    @ViewBuilder let library: () -> Library
    /// Renders in the background; absent in windows that don't render.
    @Environment(RenderScheduler.self) private var renderer: RenderScheduler?
    @Environment(MediaImports.self) private var imports: MediaImports?
    /// Holds value drags to one side of the project, for the viewer to
    /// follow (see `HeldDragFollower`); absent in previews and tests.
    @Environment(ProjectState.self) private var projectState: ProjectState?
    /// The project's way to the screen, under the loading screen until its
    /// first picture; set only in the project's own window.
    @Environment(ProjectOpening.self) private var opening: ProjectOpening?
    @Environment(\.projectHistory) private var history
    /// The Pattern Designer, which may have this window on a pattern; absent
    /// where there is none, as on the external display.
    @Environment(PatternDesignController.self) private var patternDesign: PatternDesignController?
    /// The Motion Designer over this window, whose undo the loop region's
    /// changes go on while it is open.
    @Environment(MotionDesignController.self) private var motionDesign: MotionDesignController?
    /// Whose edits these are (`ProjectState.subscript(from:)`).
    @Environment(\.editorWindowID) private var windowID

    /// Where the playhead is parked. Not read as the body is built (see
    /// `PlayheadState`), so `playheadTime` is for actions and closures.
    @State private var playhead = PlayheadState()
    /// The timelines gone into to reach this one, for the breadcrumb.
    @State private var trail = TimelineTrail()
    /// Where each timeline was left: the project window's, which its
    /// session saves with the project, or this surface's own.
    @Environment(\.timelineViewMemory) private var sharedViewMemory
    /// The window's undo, which the graph panels undo with.
    @Environment(\.undoManager) private var undoManager
    @State private var ownViewMemory = TimelineViewMemory()
    private var viewMemory: TimelineViewMemory { sharedViewMemory ?? ownViewMemory }

    private var playheadTime: CMTime {
        get { playhead.time }
        nonmutating set { playhead.time = newValue }
    }
    @State private var trimPreview = TrimPreviewModel()
    /// The timelines nested clips play, as pictures along those clips and
    /// in the trim preview.
    @State private var nestedPreviews = NestedTimelinePreviews()
    @State private var timelineNaming = TimelineNaming()
    /// What the last step of a held drag draws, to tell the next from it.
    @State private var lastHeld = LastHeld()
    /// The browser's, which follow the project from here.
    @Environment(TimelinePreviews.self) private var browserPreviews: TimelinePreviews?
    /// Turns what the surface shows into the viewer's player items (see
    /// `ViewerPipeline`); made when the surface appears, with its player
    /// and renderer.
    @State private var pipeline: ViewerPipeline?
    /// Why a file dragged in from the Finder couldn't be imported.
    @State private var dropError: String?
    @State private var stillReimport = StillReimport()
    /// The timeline shown now, kept where work that finishes later (a
    /// drop's import) reads it then: `timelineID` in such a closure is the
    /// one shown when it began.
    @State private var shownTimelineID: UUID?
    /// As tall as the person makes it, not as tall as its layers need: its
    /// areas share whatever height it has and scroll the rest.
    @AppStorage(Preferences.timelineHeight) private var timelineHeight: Double = 280
    /// The clip bin's drawer over the timeline: opened to stay, and how
    /// tall (docs/clip-bin.md).
    @AppStorage(Preferences.showsClipBin) private var showsClipBin = false
    @AppStorage(Preferences.clipBinHeight) private var clipBinHeight = ClipBinMetrics.defaultHeight
    @AppStorage(Preferences.browserMutesAddedSound) private var mutesAddedSound = false
    /// The Effects Library at the right end of the timeline.
    @AppStorage(Preferences.showsEffectsLibrary) private var showsEffectsLibrary = false
    @AppStorage(Preferences.effectsLibraryWidth) private var effectsLibraryWidth = EffectsLibraryColumn.defaultWidth
    /// The area beside the viewer, and which tab it is on. The tab only
    /// changes when the person picks one or an effect is applied.
    @AppStorage(Preferences.showsSidePanel) private var showsSidePanel = true
    @AppStorage(Preferences.sidePanelTab) private var sideTab = SidePanelTab.inspector
    @State private var effectsState = EffectsPanelState()
    /// The viewer's handles: their tool, what the arrows change, and the
    /// drag in progress (see `canvasState`).
    @State private var ownCanvasState = ViewerCanvasState()
    private var canvas: ViewerCanvasState { canvasState ?? ownCanvasState }
    /// The panel last clicked in, which wears a light border and gets the
    /// keys and the Edit menu first.
    @State private var activePanel = ActivePanel()
    @AppStorage(Preferences.showsAudioMeter) private var showsMeter = false
    /// The graph editors this surface has open, one HUD per parameter.
    @State private var ownGraphs = KeyframeGraphHUDs()
    private var graphs: KeyframeGraphHUDs { sharedGraphs ?? ownGraphs }
    /// Where new objects go in the timeline, for the panels that make them.
    @State private var newObjects = NewObjects()
    /// Where the viewer is, in the window.
    @State private var viewerFrame = CGRect.null
    @State private var browserFrame = CGRect.null
    /// Opens nested timelines out of their clips, and closes them again.
    @State private var zoom = TimelineOpening()
    @Environment(\.motionStage) private var motionStage
    /// Carries out what the timeline asks for (`TimelineHost`).
    @State private var timelineHost = SurfaceTimelineHost<Library>()

    /// How many effects the selected clip has, to notice one being applied.
    private struct AppliedEffects: Equatable {
        var clipID: UUID
        var count: Int
    }

    private var appliedEffects: AppliedEffects? {
        selectedTimelineClip.map { AppliedEffects(clipID: $0.id, count: $0.effects.count + $0.audioEffects.count) }
    }

    /// A pattern being designed has no art yet, or the picture on screen is
    /// still another timeline's.
    private var opensOnBlack: Bool {
        guard patternSession != nil else { return false }
        guard timeline?.hasClips == true else { return true }
        return pipeline.map { $0.pictureTimelineID != timelineID } ?? false
    }

    /// The project just opened has its first picture in the viewer, or none
    /// is coming: the loading screen can go.
    private var showsOpenedProject: Bool {
        guard opening?.step == .drawing, let pipeline else { return false }
        return pipeline.pictureTimelineID != nil || pipeline.buildError != nil || timeline?.hasClips != true
    }

    private var minTimelineHeight: CGFloat { patternSession == nil ? 140 : 240 }
    private let minTopAreaHeight: CGFloat = 220

    @State private var ownMusicUses = MusicUses()
    private var uses: MusicUses { musicUses ?? ownMusicUses }
    private var musicView: MusicView { uses.view(of: timelineID) }

    /// The project with its music in the open timeline, wherever that is
    /// (`EditingProject.subscript(musicIn:)`). Made by key path, so SwiftUI
    /// takes it as the same binding from one redraw to the next.
    private var shown: Binding<EditingProject> { $stored[musicIn: musicView] }
    private var project: EditingProject {
        get { shown.wrappedValue }
        nonmutating set { shown.wrappedValue = newValue }
    }

    private var timeline: Timeline? {
        project.timeline(id: timelineID)
    }

    /// The clip and effect Show Up to Here is showing, while the effect
    /// is still there.
    private var partialView: EffectsPanelState.ShowUpTo? {
        guard let showing = effectsState.showUpTo,
              project.hasEffect(showing.effectID, ofClip: showing.clipID, in: timelineID)
        else {
            return nil
        }
        return showing
    }

    /// The project as the viewer draws it: the real one, except while Show
    /// Up to Here is on, when one clip is cut short. Export and renders
    /// always use the real one.
    private var viewedProject: EditingProject { viewed(project) }

    /// What the Mask Designer has the viewer show, unless that is the
    /// project as it is.
    private var maskShowing: MaskDesign.Showing? {
        graphs.maskDesign?.showing(picked: effectsState.selectedEffectID, in: project, timelineID: timelineID)
    }

    /// `isHeld`: it is a held drag's. A cell that follows its art then keeps
    /// the size it had, so that the art isn't dragged toward a side that
    /// moves with it.
    private func viewed(_ project: EditingProject, isHeld: Bool = false) -> EditingProject {
        var project = project
        if isHeld, patternSession != nil, let cell = patternDesign?.gauge.followedCell(of: timelineID) {
            // Not an edit, which would make a scroll loop with that cell.
            project.updateTimeline(timelineID) { $0.pattern = $0.pattern?.holdingCell(cell) }
        }
        if let patternShowing { return project.viewingPattern(timelineID, as: patternShowing) }
        if let maskShowing { return maskShowing.applied(to: project, in: timelineID) }
        guard let showing = partialView else { return project }
        return project.showing(upTo: showing.effectID, ofClip: showing.clipID, in: timelineID)
    }

    /// The Pattern Designer's session on the timeline shown.
    private var patternSession: PatternDesignSession? {
        patternDesign?.session.flatMap { $0.timelineID == timelineID ? $0 : nil }
    }

    /// The view of the pattern the designer has the viewer show, unless that
    /// is its art as it is. Show Up to Here is of a clip alone.
    private var patternShowing: PatternShowing? {
        guard partialView == nil, maskShowing == nil else { return nil }
        return patternDesign?.showing(of: timelineID)
    }

    /// What the viewer shows besides the project.
    private struct ViewerInputs: Equatable {
        var pattern: PatternShowing?
        var showUpTo: EffectsPanelState.ShowUpTo?
        var mask: MaskDesign.Showing?
        var offlineMedia: Set<UUID>
    }

    private func send(_ event: ViewerPipeline.Event) {
        pipeline?.send(event)
    }

    private func showProject() {
        pipeline?.show(source(of: project))
    }

    /// What the viewer is asked to show of `project` (the real one, or a
    /// held drag's).
    private func source(of project: EditingProject, held: Bool = false) -> ViewerSource {
        ViewerSource(
            project: viewed(project, isHeld: held), renderProject: project, timelineID: timelineID,
            isPartial: partialView != nil || maskShowing != nil || patternShowing != nil, offlineMedia: offlineMedia, isHeld: held
        )
    }

    /// What the viewer's banner says while Show Up to Here is on.
    private var partialBanner: String? {
        guard let showing = partialView,
              let effect = project.clipAndLayer(showing.clipID, in: timelineID)?.clip.effects.first(id: showing.effectID)
        else {
            return nil
        }
        return "Showing up to \(effect.displayName)"
    }

    private var selectedTimelineClip: TimelineClip? {
        guard let selection, selection.timelineID == timelineID, let timeline,
              let layer = timeline.layer(id: selection.layerID)
        else {
            return nil
        }
        return layer.clips.first(id: selection.timelineClipID)
    }

    /// Says which of the files this timeline plays are offline, if any.
    private var offlineNotice: String? {
        guard let timeline, !offlineMedia.isEmpty else { return nil }
        let used = Set(timeline.layers.flatMap(\.clips).compactMap { clip -> UUID? in
            if case .media(let id) = clip.source { return id }
            return nil
        })
        let names = project.clips.filter { offlineMedia.contains($0.id) && used.contains($0.id) }.map(\.name)
        guard let first = names.first else { return nil }
        return names.count == 1
            ? "\u{201C}\(first)\u{201D} is offline: its clips play as gaps."
            : "\(names.count) media files are offline: their clips play as gaps."
    }

    var body: some View {
        followingViewer(editor)
            .environment(\.timelineViewMemory, viewMemory)
            .environment(\.musicView, musicView)
            .onChange(of: showsOpenedProject) { _, isShown in
                if isShown { opening?.ended() }
            }
    }

    /// The project as `shown`, read and written where it is kept, for the
    /// card, which outlives the redraw it is made in (see
    /// `EditorView.liveProject`).
    private var liveShown: LiveProject {
        let view = musicView
        if let projectState {
            return LiveProject(read: { projectState.value[musicIn: view] }, write: { [windowID] in projectState[from: windowID][musicIn: view] = $0 })
        }
        let shown = shown
        return LiveProject(read: { shown.wrappedValue }, write: { shown.wrappedValue = $0 })
    }

    private var designsOnPicture: Bool { graphs.designsOnPicture }
    /// Whether the Shape Designer is open, which takes shapes from the
    /// browser.
    private var designsShapes: Bool { graphs.effectDesign?.kind == .shape }
    /// What the designers open have the viewer do, here and on the external
    /// display.
    private var designing: ViewerDesigning {
        ViewerDesigning(
            mask: graphs.maskDesign.map { PenTool.DesignedMask(clipID: $0.clipID, maskID: $0.maskID) },
            brushesMask: graphs.maskDesign.map { $0.part(effectsState.selectedEffectID, in: project, timelineID: timelineID)?.kind == .subjectMask } ?? false,
            design: graphs.maskDesign,
            needsHandles: graphs.effectDesign.map { $0.kind != .color } ?? false, picksShapes: graphs.effectDesign?.kind == .shape,
            pattern: patternSession == nil ? nil : patternDesign
        )
    }

    // MARK: - Clip bin

    /// What the open clip bin takes at least of the window's height, which
    /// the timeline leaves it.
    private var openBinMinHeight: CGFloat {
        showsClipBin && patternSession == nil ? ClipBinMetrics.minHeight : 0
    }

    /// The clip bin's drawer under the panels over the timeline, `room`
    /// being how tall it can be.
    private func clipBinHolder(room: CGFloat) -> ClipBinHolder<some View> {
        let height = ClipBinMetrics.height(clipBinHeight, room: room)
        return ClipBinHolder(
            isOpen: showsClipBin, isOffered: patternSession == nil, height: height, count: project.clipBin.count,
            takes: { [project] in $0.contains(where: project.canStow) }
        ) {
            ClipBinDrawer(
                project: shown,
                height: Binding(get: { height }, set: { clipBinHeight = Double($0) }),
                maxHeight: ClipBinMetrics.height(.infinity, room: room),
                onAddToTimeline: useBinClips
            )
            .editorPanel(.clipBin, activePanel)
            .disabled(designsOnPicture)
        }
    }

    /// Puts clips of the bin on the open timeline at the playhead, back to
    /// back, as Add to Timeline in the browser puts clips.
    private func useBinClips(_ ids: [UUID]) {
        let pieces = project.binPieces(ids)
        guard !pieces.isEmpty else { return }
        let before = project.timeline(id: timelineID)
        guard let layerID = drops.add(pieces, atPlayhead: playhead.actionTime, takingFromBin: ids) else { return }
        newObjects.show(layerAddedTo: layerID, newTo: before)
    }

    private var editor: some View {
        GeometryReader { geometry in
            let maxTimelineHeight = max(minTimelineHeight, geometry.size.height - minTopAreaHeight - openBinMinHeight)
            let resolvedTimelineHeight = CGFloat(timelineHeight).clamped(between: minTimelineHeight, and: maxTimelineHeight)
            let binRoom = geometry.size.height - minTopAreaHeight - resolvedTimelineHeight

            VStack(spacing: 0) {
                TimelineHeaderBar(
                    project: shown, timelineID: Binding(get: { timelineID }, set: { selectTimeline($0) }),
                    trail: trail.timelines, onLeaveTo: { leaveTimeline(to: $0) },
                    projectName: projectName, projectSize: projectSize,
                    musicUse: MusicUsePicker(project: stored, view: musicView) { [uses, timelineID] in
                        uses.show(timelineID, through: $0)
                    }
                ) {
                    headerActions
                }
                .disabled(designsOnPicture || patternSession != nil)

                HStack(spacing: 0) {
                    BrowserColumn(activePanel: activePanel, available: geometry.size.width, library: library)
                        // For the Generators tab, which starts a clip at
                        // the playhead; read as it acts, not as it draws.
                        .environment(playhead)
                        .disabled(designsOnPicture && !designsShapes)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { browserFrame = $0 }
                        .onChange(of: designsShapes ? browserFrame : .null, initial: true) { _, frame in graphs.designerCard?.assetsFrame = frame }
                    ViewerPanel(
                        playback: playback,
                        hasContent: timeline?.layers.contains { !$0.clips.isEmpty } ?? false,
                        frameSize: timeline?.frameSize ?? CGSize(width: 16, height: 9),
                        frameRate: timeline?.frameRate ?? 24,
                        buildError: pipeline?.buildError,
                        offlineNotice: offlineNotice,
                        trimPreview: trimPreview,
                        banner: partialBanner,
                        onClearBanner: { effectsState.showUpTo = nil },
                        handles: ViewerHandlesSource(
                            project: shown, timelineID: timelineID, selection: selection,
                            effectsState: effectsState, playhead: playhead, state: canvas, designing: designing
                        ),
                        onSeek: { scrub(to: $0) }
                    )
                    .editorPanel(.viewer, activePanel)
                    // The Mask Designer works on the picture, which it
                    // leaves lit and live.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewerFrame = $0 }
                    .onChange(of: !designsOnPicture ? .null : viewerFrame, initial: true) { _, frame in graphs.designerCard?.liveFrame = frame }
                    // Its card has the mask's rows, so they aren't here too.
                    if showsSidePanel, !designsOnPicture {
                        SidePanelColumn(
                            project: shown, timelineID: timelineID, selection: $selection, clip: selectedTimelineClip, playhead: playhead,
                            playback: playback, effects: effectsState, analysis: analysis, activePanel: activePanel,
                            available: geometry.size.width, onSeek: { scrub(to: $0) }, onClose: { showsSidePanel = false }
                        )
                        .transition(.move(edge: .trailing))
                    }
                }
                .editorAnimation(Design.Motion.panel, value: showsSidePanel)
                .frame(maxHeight: .infinity)
                .modifier(clipBinHolder(room: binRoom))

                // The Pattern Designer's card has the other designers' grip.
                if patternSession == nil {
                    TimelineResizeHandle(
                        height: Binding(get: { resolvedTimelineHeight }, set: { timelineHeight = Double($0) }),
                        minHeight: minTimelineHeight,
                        maxHeight: maxTimelineHeight,
                        isBinOpen: showsClipBin,
                        binCount: project.clipBin.count,
                        onClick: { showsClipBin.toggle() }
                    )
                }

                VStack(spacing: 0) {
                    // With a pattern being designed, the card with its timeline
                    // and settings.
                    if let patternDesign, patternSession != nil {
                        // A designer open on the art takes the keys, Done's
                        // and Cancel's among them.
                        let isResting = graphs.designerCard != nil
                        if let card = patternDesign.card {
                            DraftCardGrip(card: card, height: Binding(
                                get: { resolvedTimelineHeight },
                                set: { timelineHeight = Double($0.clamped(between: minTimelineHeight, and: maxTimelineHeight)) }
                            ))
                            .disabled(isResting)
                            Design.hairline.frame(height: 1)
                        }
                        PatternDesignerBar(
                            design: patternDesign, playback: playback, playhead: playhead,
                            frameRate: timeline?.frameRate ?? 24, frame: timeline?.frameDuration ?? .zero, hasArt: timeline?.hasClips == true,
                            isOnePicture: timeline?.isOnePicture == true,
                            hasRipple: timeline?.pattern?.ripples.contains(where: \.enabled) == true, duration: timeline.map { PatternDurationField(project: shown, timeline: $0, isLarge: false) },
                            onSeek: { scrub(to: $0) }
                        )
                        .disabled(isResting)
                    }
                    HStack(spacing: 0) {
                        timelineView
                            .editorPanel(.timeline, activePanel)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [zoom] in zoom.frame = $0 }
                        if patternSession != nil, PatternDesignerSettings.fit(in: geometry.size.width - (showsEffectsLibrary ? EffectsLibraryColumn.width(effectsLibraryWidth, in: geometry.size.width) : 0)) {
                            PatternDesignerSettings(project: shown, timelineID: timelineID, playhead: playhead) { scrub(to: $0) }
                        }
                        if showsMeter, hasSound {
                            AudioMeterView(playback: playback)
                                .frame(width: AudioMeterView.columnWidth)
                                .grooved(.leading)
                                .transition(.move(edge: .trailing))
                        }
                        if showsEffectsLibrary {
                            EffectsLibraryColumn(
                                project: shown, timelineID: timelineID, selection: selection, effects: effectsState,
                                activePanel: activePanel, available: geometry.size.width, onClose: { showsEffectsLibrary = false }
                            )
                            .transition(.move(edge: .trailing))
                        }
                    }
                    .frame(height: resolvedTimelineHeight)
                    .disabled(designsOnPicture)
                    .editorAnimation(Design.Motion.panel, value: showsEffectsLibrary)
                    .editorAnimation(Design.Motion.panel, value: showsMeter)
                }
                .modifier(InPlaceCard(isShown: patternSession != nil))
            }
        }
        // While the Keyframe Designer is open, its card stands along the
        // bottom and the rest of the editor takes no input and, but for the
        // picture, is dimmed, as for the motion designer (see `EditorView`). The Mask Designer
        // leaves the viewer, so the other panels are disabled one by one.
        .disabled(graphs.designerCard != nil && !designsOnPicture)
        .overlay { DraftCardStage(card: graphs.designerCard, viewer: canvas) }
        .environment(graphs)
        .environment(effectsState)
        .environment(activePanel)
        .environment(newObjects)
        .environment(nestedPreviews)
        .environment(timelineNaming)
        .environment(\.stillReimport, stillReimport)
        .background(ActivePanelMonitor(active: activePanel))
        .background {
            if let projectState {
                HeldDragFollower(state: projectState, draw: drawHeld, end: heldDragEnded)
            }
        }
        .modifier(ActivePanelPublisher(active: activePanel))
        .modifier(BrowserSkimEnding(active: activePanel, playback: playback))
        .onReceive(NotificationCenter.default.publisher(for: .revealEffect)) { note in
            if let id = note.object as? UUID { effectsState.select(effect: id) }
        }
        // A pattern opens on black, not on the timeline before it.
        .onChange(of: opensOnBlack, initial: true) { _, isBlack in playback.isBlackedOut = isBlack }
        // Applying an effect shows the effects list; nothing else does.
        .onChange(of: appliedEffects) { old, new in
            if let old, let new, old.clipID == new.clipID, new.count > old.count {
                showsSidePanel = true
                sideTab = .effects
            }
        }
        // A Path or Path Mask just added, with no path yet, picks the pen
        // to draw it, selected (docs/pen-tool.md); not one undo or redo
        // brought back.
        .onChange(of: project) { old, new in
            guard undoManager.map({ !$0.isUndoing && !$0.isRedoing }) ?? true,
                  let added = new.pathsAwaitingPen(since: old, in: timelineID).last
            else { return }
            selection = TimelineSelection(timelineID: timelineID, layerID: added.layerID, timelineClipID: added.clipID)
            effectsState.select(effect: added.effectID)
            canvas.drawWithPen(added.effectID, kind: added.kind, onClip: added.clipID)
        }
        .onChange(of: project, initial: true) { _, project in
            graphs.update(project: project)
            // Volumes aren't part of the composition: the player's audio
            // taps read them as they play, so an edit is heard without a
            // rebuild. Worked out here, once per edit, rather than in
            // `body`, which also runs for selection and playhead changes.
            playback.mixCurves.replace(with: MixCurves.of(viewed(project), forPreview: true))
            playback.scrubAudio.forget()
            playback.tapeScrub.forget()
            // The loop stays where it is; what it may loop follows the
            // timeline's length and frames.
            if let timeline = project.timeline(id: timelineID) {
                playback.loop.update(duration: timeline.duration, frameDuration: timeline.frameDuration)
            }
            // The browser's timeline filmstrips, values included, which the
            // browser itself isn't redrawn for.
            updatePreviews()
            // Show Up to Here lets go of an effect that is gone.
            if effectsState.showUpTo != nil, partialView == nil { effectsState.showUpTo = nil }
            showLastFrame()
            // The viewer works out what the edit changed (see
            // `ViewerPipeline.show`).
            showProject()
        }
        // Their footage is read from its ProRes copies once they are made.
        .onChange(of: renderer?.viewerCopies.version) { updatePreviews() }
        // A package changed in the Effects folder draws again, its content
        // hash in the composition's key.
        .onChange(of: EffectPackageStatus.shared.revision) { showProject() }
        .onAppear {
            let selection = $selection
            canvas.copies = { [copies = renderer?.viewerCopies] in copies?.index }
            canvas.newObjects = newObjects
            newObjects.goInDesigns(of: graphs, canvas: canvas, effects: effectsState, activePanel: activePanel)
            graphs.keepsSpaceFromPlaying = { [weak canvas = canvas] in canvas?.keepsSpaceFromPlaying ?? false }
            canvas.follow(playhead: playhead, effects: effectsState, select: { selection.wrappedValue = $0 })
            effectsState.paintWithBrush = { [weak canvas = canvas, weak effectsState = effectsState] _, effectID in
                effectsState?.select(effect: effectID)
                canvas?.paintWithBrush()
            }
            trail.start(at: timelineID, in: project)
            patternDesign?.goBack = { [zoom, motionStage, viewMemory] pattern, outer, change in
                let left = viewMemory.parked(outer.id)?.selection?.timelineClipID
                zoom.leave(into: outer.clips(playing: pattern, first: left), on: motionStage, change: change)
            }
            playhead.liveTime = { [playback] in playback.isPlaying ? playback.player.currentTime() : nil }
            playback.loop.undoPlaces = loopUndoPlaces()
            graphs.connect(
                playback: playback, undoManager: undoManager, projectState: projectState, history: history, windowID: windowID,
                onSeek: { scrub(to: $0) }
            )
        }
        .onChange(of: musicView, initial: true) { _, _ in
            let project = shown
            graphs.onEdit = { change in change(&project.wrappedValue) }
        }
        .onChange(of: designing, initial: true) { _, designing in canvas.designing = designing }
        .onChange(of: undoManager) { _, _ in connectGraphsUndo() }
        .onChange(of: [
            graphs.designerCard.map(ObjectIdentifier.init), motionDesign?.session.map(ObjectIdentifier.init), patternSession.map(ObjectIdentifier.init),
        ]) { _, _ in playback.loop.undoPlacesChanged() }
        // The graph windows undo the designer's steps while it is open, and
        // the pattern's last frame shows for as long as it is asked for.
        .onChange(of: patternSession.map(ObjectIdentifier.init)) { _, _ in
            connectGraphsUndo()
            if patternSession != nil { activePanel.current = .timeline } else { canvas.returnToArrow() }
        }
        // A designer's tool goes with it: left picked, the next press on the
        // picture drew where a handle was meant.
        .onChange(of: graphs.designerCard == nil) { _, isClosed in
            if isClosed { canvas.returnToArrow() }
        }
        .onChange(of: patternSession != nil && patternDesign?.showsLastFrame == true && timeline?.isOnePicture == false) { _, shows in
            if shows { showLastFrame() } else { trimPreview.clear() }
        }
        .onDisappear {
            canvas.stopFollowing(playhead)
            playback.loop.undoPlaces = { [] }
            park(timelineID)
            graphs.disconnect()
            patternDesign?.goBack = nil
            // These hold this surface, whose state holds them: kept, they
            // would keep it, and the project, alive.
            timelineHost.surface = nil
            stillReimport.run = { _ in }
            effectsState.drawWithPen = nil
            effectsState.paintWithBrush = nil
        }
        .onChange(of: timelineID, initial: true) { _, id in
            shownTimelineID = id
            // Set again for each timeline: set as the window appeared, it
            // looked for the clip in the empty project it starts with.
            effectsState.drawWithPen = { [weak canvas = canvas, weak effectsState = effectsState, weak projectState = projectState] clipID, effectID in
                guard let effect = projectState?.value.clipAndLayer(clipID, in: id)?.clip.effect(id: effectID) else { return }
                effectsState?.select(effect: effectID)
                canvas?.drawWithPen(effectID, kind: effect.kind, onClip: clipID)
            }
        }
        .modifier(DesignerRequests(
            project: shown, stored: liveShown, timelineID: timelineID, selection: $selection, graphs: graphs, effects: effectsState,
            canvas: canvas, playhead: playhead, playback: playback, analysis: analysis, activePanel: activePanel,
            projectState: projectState, viewerFrame: viewerFrame, browserFrame: browserFrame, scrub: { scrub(to: $0) }
        ))
        .onChange(of: timelineID) { oldValue, newValue in
            let arrival = trail.arrive(
                at: newValue, from: oldValue, in: project, forDesigner: patternDesign?.mode.timelineID == newValue
            )
            if arrival == .chosen { uses.show(newValue, through: nil) }
            canvas.returnToArrow()
            park(oldValue)
            let time = showParked(newValue)
            send(.timelineChanged(source(of: project), at: time))
        }
        .onChange(of: ViewerInputs(pattern: patternShowing, showUpTo: partialView, mask: maskShowing, offlineMedia: offlineMedia)) { _, _ in
            showProject()
        }
    }

    /// The playhead, which the graphs and the renderer start from, and
    /// where playing stopped. What else the viewer follows (renders, the
    /// package, motion blur, play and pause, value gestures) its pipeline
    /// follows on its own.
    private func followingViewer(_ content: some View) -> some View {
        content
        // Wherever it stops, playing or scrubbing, is where rendering starts.
        // The tape scrubber moves the player while paused; the parked
        // playhead goes with it.
        .background {
            PlayheadFollower(
                playhead: playhead, playback: playback,
                onMove: { time in
                    graphs.playhead = time
                    renderer?.playhead = time
                },
                onTapeScrub: { time in
                    renderer?.noteActivity()
                    playheadTime = time
                }
            )
        }
        .onChange(of: playback.isPlaying) { _, playing in
            // The parked playhead doesn't follow playback (see
            // `TimelineView.playheadTime`); it catches up where it stopped.
            // Its time, not the player's: a seek just asked for (stepping a
            // frame pauses, then seeks) is there at once.
            if !playing { playheadTime = playback.currentTime }
        }
        .messageAlert("Import Failed", message: $dropError)
        .onAppear {
            if pipeline == nil { pipeline = ViewerPipeline(playback: playback, renderer: renderer) }
            let time = showParked(timelineID)
            send(.appeared(source(of: project), at: time))
        }
    }

    @ViewBuilder
    private var timelineView: some View {
        // The host acts through this surface as it is now: its bindings,
        // and what it was given at this redraw (the timeline, the analysis).
        let _ = timelineHost.surface = self
        let _ = stillReimport.run = { reimportAsVideo($0) }
        if let timeline {
            TimelineView(
                project: project,
                timeline: timeline,
                timelineID: timelineID,
                selection: selection,
                beatTracks: analysis.beats,
                beatClicks: playback.beatClicks,
                playback: playback,
                playhead: playhead,
                host: timelineHost,
                showsEffectsLibrary: $showsEffectsLibrary,
                showsSidePanel: $showsSidePanel,
                showsEffects: showsSidePanel && sideTab == .effects,
                showsMeter: $showsMeter,
                effectsState: effectsState,
                focus: clipFocus
            )
            .equatable()
        } else {
            ContentUnavailableView("No Timeline Selected", systemImage: "timeline.selection")
        }
    }

    /// Media dragged from the browser becomes ordinary clips, back to back
    /// in the order it was dragged. Dropped on a layer it goes onto it at the
    /// drop time, if it all fits and the layer is the right kind; otherwise,
    /// or dropped elsewhere, onto new layers at `newLayer`, or at the top
    /// and of each asset's default kind. Clips from the clip bin leave it.
    fileprivate func dropScenes(_ payloads: [MediaDragPayload], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace? = nil) -> Bool {
        activePanel.current = .timeline
        let dropped = MediaDragPayload(payloads)
        return drops.place(dropped.pieces, onLayer: layerID, at: time, newLayer: newLayer, takingFromBin: dropped.binClipIDs)
    }

    /// Files dragged in from the Finder (`TimelineDrops.drop`).
    fileprivate func dropFiles(_ urls: [URL], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?) {
        activePanel.current = .timeline
        drops.drop(urls, onLayer: layerID, at: time, newLayer: newLayer)
    }

    /// Puts what is dropped, or added from the clip bin, on this timeline.
    private var drops: TimelineDrops {
        let timelineID = timelineID
        return TimelineDrops(
            project: shown, timelineID: timelineID, selection: $selection, mutesSound: mutesAddedSound,
            isShown: { (shownTimelineID ?? timelineID) == timelineID },
            packageURL: renderer?.packageURL, imports: imports, newObjects: newObjects, onError: { dropError = $0 }
        )
    }

    private func reimportAsVideo(_ assetID: UUID) {
        Task {
            await MediaImportFlow.reimportAsVideo(
                assetID, packageURL: renderer?.packageURL, project: shown, imports: imports, onError: { dropError = $0 }
            )
        }
    }

    /// What the timeline asks for: its edit, then what is selected after
    /// it, then what it asks of the viewer and the panels.
    fileprivate func handle(_ action: TimelineAction) {
        if let edit = action.edit(in: timelineID, sceneTracks: analysis.tracks) {
            if edit.placesClips { placeClips(edit.apply) } else { edit.apply(&project) }
        }
        let selected = action.selection(after: selection, on: timelineID, in: project)
        if selection != selected { selection = selected }
        switch action {
        case .scrub(let time):
            scrub(to: time)
        case .openTimeline(let id, let clipID):
            enterTimeline(id, from: clipID)
        case .trimPreview(let clip, let frames):
            showTrimPreview(of: clip, frames: frames)
        case .cutPreview(let outgoing, let incoming):
            let clips = trimPreviewClips
            trimPreview.showCut(
                outgoing: outgoing.flatMap { clips?.ends(of: $0)?.last }, incoming: incoming.flatMap { clips?.ends(of: $0)?.first }
            )
        case .setShowsEffects(let on):
            if on { showsSidePanel = true; sideTab = .effects } else { sideTab = .inspector }
        default:
            break
        }
    }

    /// Makes an edit that may place clips, with what it places attached to
    /// the music in the same write (`reattachedToMusic`), unless a locked
    /// clip is in the way of that, which the edit alone may not be.
    @discardableResult
    private func placeClips<Result>(_ edit: (inout EditingProject) -> Result) -> Result {
        let before = stored
        var edited = before
        let result = edit(&edited[musicIn: musicView])
        if let attached = edited.reattachedToMusic(from: before), projectState?.allows(attached, from: windowID) ?? true {
            edited = attached
        }
        stored = edited
        return result
    }

    fileprivate var sceneTracks: [UUID: ChangeScoreTrack] { analysis.tracks }

    fileprivate var currentProject: EditingProject { project }

    // MARK: -

    /// The browser's and the nested clips' pictures of timelines.
    private func updatePreviews() {
        let copies = renderer?.viewerCopies.index
        (browserPreviews ?? .shared).projectChanged(stored, copies: copies)
        nestedPreviews.projectChanged(stored, copies: copies)
    }

    private var hasSound: Bool { timeline.map(project.offersSound) ?? true }

    /// Show Last Frame: the finished pattern's first and last frames over the
    /// viewer, to judge how it loops.
    private func showLastFrame() {
        guard patternDesign?.showsLastFrame == true, patternSession != nil, let ends = trimPreviewClips?.ownEnds() else { return }
        trimPreview.show(ends)
    }

    private func connectGraphsUndo() {
        graphs.undoManager = patternSession?.undoManager ?? undoManager
        playback.loop.undoPlaces = loopUndoPlaces()
    }

    /// Where the loop region's changes are undone, as asked then: in the
    /// designer in front, or the window's undo.
    private func loopUndoPlaces() -> () -> [LoopUndo] {
        let graphs = graphs, motionDesign = motionDesign, patternDesign = patternDesign, history = history, undoManager = undoManager
        return { [weak graphs, weak motionDesign, weak patternDesign, weak history, weak undoManager] in
            let drafts = [graphs?.designerCard?.undo, motionDesign?.card?.undo, patternDesign?.session?.draftUndo]
            var places = drafts.compactMap { $0.map { LoopUndo(manager: $0.manager, stepAdded: $0.stepAdded) } }
            if let manager = history?.undoManager ?? undoManager {
                places.append(LoopUndo(manager: manager, stepAdded: { [weak history] in history?.forgetLastStep() }))
            }
            return places
        }
    }

    /// Shows a slipped clip's first and last frames over the viewer, or the
    /// frame at the edge being trimmed, or stops with nil.
    private func showTrimPreview(of clip: TimelineClip?, frames: TrimPreviewFrames) {
        guard let clip else {
            trimPreview.clear()
            showLastFrame()
            return
        }
        trimPreview.show(trimPreviewClips?.ends(of: clip), frames: frames)
    }

    /// The frames of the timeline's clips, for the trim preview.
    private var trimPreviewClips: TrimPreviewClips? {
        timeline.map { TrimPreviewClips(project: project, timeline: $0, preview: nestedPreviews.preview) }
    }

    /// Scrubbing moves the shared playhead and seeks the player directly —
    /// the player always shows the whole composited timeline (every layer
    /// stacked together), not just one selected clip, so no per-clip time
    /// translation is needed here.
    private func scrub(to time: CMTime) {
        renderer?.noteActivity()
        // Held to a designer's clip, while one holds it.
        let time = playback.held(time)
        playheadTime = time
        playback.seek(to: time)
    }

    /// Keeps where `timelineID` was left: the playhead (where playing had
    /// reached, if it was), the clip selected in it and its loop region.
    private func park(_ timelineID: UUID) {
        Self.park(timelineID, playhead: playhead, selection: selection, loop: playback.loop.region, in: viewMemory)
    }

    private static func park(
        _ timelineID: UUID, playhead: PlayheadState, selection: TimelineSelection?, loop: LoopRegion?,
        in memory: TimelineViewMemory
    ) {
        let time = playhead.actionTime
        memory.update(timelineID) { parked in
            parked.time = time
            parked.selection = selection?.timelineID == timelineID ? selection : nil
            parked.loop = loop
        }
    }

    /// Shows `timelineID` where it was left: the playhead there (its start
    /// the first time, held back to its end if an edit since shortened
    /// it), its loop region, and the clip selected then, unless one in it
    /// is selected already (from Find All). Returns the playhead's time.
    /// While it is shown, saving reads them from here.
    @discardableResult
    private func showParked(_ timelineID: UUID) -> CMTime {
        let memory = viewMemory
        let time = memory.time(in: timelineID, of: project)
        playback.showTimeline(from: time)
        if let timeline = project.timeline(id: timelineID) {
            // The same region as the project's other windows on it.
            playback.loop.shared = projectState?.loopRegions
            playback.loop.show(
                memory.parked(timelineID)?.loop, duration: timeline.duration, frameDuration: timeline.frameDuration,
                timelineID: timelineID
            )
        }
        playheadTime = time
        if selection?.timelineID != timelineID {
            selection = memory.selection(in: timelineID, of: project)
        }
        memory.noteOpen(timelineID)
        let selection = $selection
        memory.register("surface") { [playhead, memory, loop = playback.loop] in
            Self.park(timelineID, playhead: playhead, selection: selection.wrappedValue, loop: loop.region, in: memory)
        }
        return time
    }

    /// Goes into a nested timeline, from its clip, keeping where it came
    /// from for the breadcrumb.
    private func enterTimeline(_ nestedID: UUID, from clipID: UUID?) {
        guard nestedID != timelineID, let nested = project.timeline(id: nestedID) else { return }
        if let patternDesign {
            // A pattern opens in its designer.
            guard patternDesign.allowsShowing(nestedID) else { return }
            if nested.isPattern {
                return zoom.enter(clipID, on: motionStage, isShown: { shownTimelineID == nestedID }) { patternDesign.open(nestedID) }
            }
        }
        uses.enter(nestedID, from: clipID, in: timelineID, of: stored)
        trail.enter(nestedID, from: timelineID)
        zoom.enter(clipID, on: motionStage, isShown: { shownTimelineID == nestedID }) { selectTimeline(nestedID) }
    }

    /// Goes back out to a timeline on the trail, and drops it and what is
    /// after it.
    private func leaveTimeline(to index: Int) {
        // What is open in the timeline gone back to: the next on the trail.
        let inner = trail.timelines.indices.contains(index + 1) ? trail.timelines[index + 1] : timelineID
        guard let target = trail.leave(to: index) else { return }
        let left = viewMemory.selection(in: target, of: project)?.timelineClipID
        zoom.leave(into: project.timeline(id: target)?.clips(playing: inner, first: left) ?? [], on: motionStage) { selectTimeline(target) }
    }

    /// Shows a step of a value drag held to one side of the project: heard
    /// at once, its graphs moved, and drawn with the item as it is
    /// (`showValues`). Returns whether the viewer drew it. A step that
    /// changes what the item is built from lets the drag go to the project,
    /// as edits other than drags do.
    private func drawHeld(_ stored: EditingProject, after storedBefore: EditingProject?) -> Bool {
        let held = stored[musicIn: musicView], previous = storedBefore?[musicIn: musicView]
        playback.mixCurves.replace(with: MixCurves.of(viewed(held), forPreview: true))
        graphs.update(project: held)
        let source = source(of: held, held: true)
        let key = CompositionKey(project: source.project)
        // The step before's, worked out then.
        let before = previous.flatMap { _ in lastHeld.key }
            ?? CompositionKey(project: viewed(previous ?? project, isHeld: previous != nil))
        lastHeld.key = key
        // Retiming waits for the mouse to be released; volume and pan need
        // no picture.
        guard key != before, !key.differsOnlyInSpeed(from: before) else { return false }
        if pipeline?.showHeld(source, composition: key) == true { return true }
        projectState?.letGo()
        return false
    }

    /// A held drag ended, with its last value in the project or, cancelled,
    /// none. The sound, the graphs and the picture go back to the project,
    /// whose values the item draws as it is.
    private func heldDragEnded(drew: Bool) {
        lastHeld.key = nil
        playback.mixCurves.replace(with: MixCurves.of(project, forPreview: true))
        graphs.update(project: project)
        if drew { pipeline?.endHeld(source(of: project)) }
    }
}

/// The surface's side of its timeline: what the timeline asks for, done
/// through the surface as it was last drawn (`TimelineEditorSurface.handle`).
/// One object for the surface's life, so the timeline, which compares it
/// by identity, isn't redrawn because the surface was.
///
/// Not observable: the surface sets `surface` as it draws, and a watched
/// write there would ask for another redraw each time.
@MainActor
private final class SurfaceTimelineHost<Library: View>: TimelineHost {
    /// The surface as last drawn; nil once it has disappeared, which lets
    /// go of it (its state holds this host, so holding it would keep both).
    var surface: TimelineEditorSurface<Library>?

    /// The surface to act through. A timeline whose surface has gone asks
    /// for nothing: it is gone too.
    private var current: TimelineEditorSurface<Library>? {
        assert(surface != nil, "The timeline acted after its editor surface disappeared")
        return surface
    }

    func dispatch(_ action: TimelineAction) {
        current?.handle(action)
    }

    func dropScenes(_ payloads: [MediaDragPayload], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?) -> Bool {
        current?.dropScenes(payloads, onLayer: layerID, at: time, newLayer: newLayer) ?? false
    }

    func dropFiles(_ urls: [URL], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?) {
        current?.dropFiles(urls, onLayer: layerID, at: time, newLayer: newLayer)
    }

    func sceneTracks() -> [UUID: ChangeScoreTrack] {
        current?.sceneTracks ?? [:]
    }

    func readProject() -> EditingProject {
        current?.currentProject ?? .empty
    }
}

extension TimelineEditorSurface where Library == EmptyView {
    init(
        project: Binding<EditingProject>,
        timelineID: UUID,
        selectTimeline: @escaping (UUID) -> Void = { _ in },
        selection: Binding<TimelineSelection?>,
        playback: PlaybackModel,
        analysis: AssetAnalysis,
        offlineMedia: Set<UUID> = []
    ) {
        self.init(
            stored: project, timelineID: timelineID, selectTimeline: selectTimeline, selection: selection,
            playback: playback, analysis: analysis, offlineMedia: offlineMedia
        ) {
            EmptyView()
        }
    }
}
