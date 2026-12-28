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
    @Environment(\.projectHistory) private var history
    /// The Pattern Designer, which may have this window on a pattern; absent
    /// where there is none, as on the external display.
    @Environment(PatternDesignController.self) private var patternDesign: PatternDesignController?
    /// Whose edits these are (`ProjectState.subscript(from:)`).
    @Environment(\.editorWindowID) private var windowID

    /// Where the playhead is parked. Not read as the body is built (see
    /// `PlayheadState`), so `playheadTime` is for actions and closures.
    @State private var playhead = PlayheadState()
    /// The timelines gone into to reach this one, outermost first: what the
    /// header's breadcrumb offers to go back to.
    @State private var trail: [UUID] = []
    /// The timeline the last step into or out of a nested one chose, to
    /// tell it from one chosen another way (the browser, the menu), whose
    /// trail is the timelines it is inside.
    @State private var trailTarget: UUID?
    /// The trail to the timeline the Pattern Designer was opened from.
    @State private var trailBeforeDesigner: (timelineID: UUID, trail: [UUID])?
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
    /// The Effects Library at the right end of the timeline, and which tab it is on.
    @AppStorage(Preferences.showsEffectsLibrary) private var showsEffectsLibrary = false
    @AppStorage(Preferences.effectsLibraryTab) private var effectsLibraryTab = EffectsLibraryTab.effects
    /// The area beside the viewer, and which tab it is on. The tab only
    /// changes when the person picks one or an effect is applied.
    @AppStorage(Preferences.showsSidePanel) private var showsSidePanel = true
    @AppStorage(Preferences.sidePanelTab) private var sideTab = SidePanelTab.inspector
    /// Whether the effects panel shows its keyframe lanes; its toggle is on
    /// the side panel's tab bar.
    @AppStorage(Preferences.effectsPanelShowsKeyframeLanes) private var showsKeyframeLanes = true
    /// Each side panel tab keeps its own width, and so does the browser.
    @AppStorage(Preferences.effectsPanelWidth) private var effectsPanelWidth = 640.0
    @AppStorage(Preferences.inspectorPanelWidth) private var inspectorPanelWidth = 280.0
    @AppStorage(Preferences.effectsLibraryWidth) private var effectsLibraryWidth = 280.0
    @AppStorage(Preferences.browserWidth) private var browserWidth = 260.0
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

    /// The narrowest each panel gets: the effects panel needs room for its
    /// lanes beside its controls, and the inspector for two numbers or a
    /// text's row of alignments (`InspectorWidthTests`).
    private static var effectsMinWidth: CGFloat { 480 }
    private static var inspectorMinWidth: CGFloat { 280 }
    private static var browserMinWidth: CGFloat { 200 }

    /// The widest the side panel gets, so the viewer keeps room.
    private func sideMaxWidth(in available: CGFloat) -> CGFloat {
        available * 0.55
    }

    private func browserMaxWidth(in available: CGFloat) -> CGFloat {
        available * 0.4
    }

    private static var libraryMinWidth: CGFloat { 220 }

    /// The widest the effects library gets, so the timeline keeps room.
    private func libraryMaxWidth(in available: CGFloat) -> CGFloat {
        max(Self.libraryMinWidth, available * 0.4)
    }

    /// The effects library's width: as dragged, held to a window that may
    /// have been narrowed since.
    private func libraryWidth(in available: CGFloat) -> CGFloat {
        CGFloat(PanelResizeHandle.clamped(effectsLibraryWidth, min: Self.libraryMinWidth, max: libraryMaxWidth(in: available)))
    }

    private var sideWidth: Binding<Double> {
        sideTab == .effects ? $effectsPanelWidth : $inspectorPanelWidth
    }

    private var sideMinWidth: CGFloat {
        sideTab == .effects ? Self.effectsMinWidth : Self.inspectorMinWidth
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

    private var selectedInfo: ResolvedClipInfo? {
        guard let selectedTimelineClip else { return nil }
        return project.resolvedInfo(for: selectedTimelineClip)
    }

    var body: some View {
        followingViewer(editor)
            .environment(\.timelineViewMemory, viewMemory)
            .environment(\.musicView, musicView)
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
            needsHandles: graphs.effectDesign.map { $0.kind != .color } ?? false, picksShapes: graphs.effectDesign?.kind == .shape,
            pattern: patternSession == nil ? nil : patternDesign
        )
    }

    /// The Mask Designer on a clip, selected so the viewer's tools draw on
    /// it, with its mask picked so what they draw is a part of it.
    private func openMaskDesigner(onClip clipID: UUID, mask maskID: UUID?) {
        guard let found = project.clipAndLayer(clipID, in: timelineID), project.hasEffectStack(found.clip) else { return }
        guard projectState?.lockedClipIDs.contains(clipID) != true else {
            projectState?.onRefused(.lockedClip)
            return
        }
        graphs.update(project: project)
        effectsState.showUpTo = nil
        let selected = TimelineSelection(timelineID: timelineID, layerID: found.layer.id, timelineClipID: clipID)
        if selection != selected { selection = selected }
        let stored = liveShown
        let shows = graphs.showMaskDesigner(KeyframeDesignerKey(timelineID: timelineID, clipID: clipID), mask: maskID) { design, _ in
            MaskDesigner(hud: graphs, design: design, timelineID: timelineID, effects: effectsState, playhead: playhead) {
                EffectsPanel(
                    // Read through the graphs' project, which says when it
                    // changed: the card's content isn't this view's.
                    project: Binding(get: { [graphs] in _ = graphs.project; return stored.read() }, set: { stored.write($0) }),
                    timelineID: timelineID, selection: selected, playhead: playhead, state: effectsState,
                    onSeek: { time in scrub(to: time) }, onSelectTransition: { _ in }, playback: playback, onlyEffect: design.maskID,
                    sceneTracks: { [analysis] in analysis.tracks }
                )
            }
            .environment(graphs)
            .environment(activePanel)
        }
        guard shows, let mask = graphs.maskDesign?.maskID else { return }
        graphs.designerCard?.liveFrame = viewerFrame
        activePanel.current = .viewer
        let picked = effectsState.selectedEffectID
        let isPart = picked.flatMap { project.clipAndLayer(clipID, in: timelineID)?.clip.effect(id: $0) }?.part?.mask == mask
        // The selection's change clears what is picked, in its own turn.
        Task { @MainActor in if !isPart || effectsState.selectedEffectID == nil { effectsState.select(effect: isPart ? picked : mask) } }
        // Inside the clip, or there is nothing to draw on.
        let frame = timeline?.frameDuration ?? .zero
        if playhead.time < found.clip.startOffset || playhead.time >= found.clip.endOffset {
            scrub(to: playhead.time < found.clip.startOffset ? found.clip.startOffset : CMTimeSubtract(found.clip.endOffset, frame))
        }
    }

    /// The Text Designer, or another that works on one effect of a clip, on
    /// the one named or that it finds, the clip selected for the handles.
    private func openEffectDesigner(_ kind: EffectDesignerKind, onClip clipID: UUID, effect named: UUID?) {
        // What is picked as it opens, which selecting the clip clears.
        let picked = named ?? effectsState.selectedEffectID
        guard let found = project.clipAndLayer(clipID, in: timelineID), project.hasEffectStack(found.clip) else { return }
        let worked = kind.effect(in: found.clip, picked: picked)
        guard worked != nil || kind.adds != nil else { return }
        guard projectState?.lockedClipIDs.contains(clipID) != true else {
            projectState?.onRefused(.lockedClip)
            return
        }
        // The Shape Designer has all of its clip's shapes, and the Color
        // Designer its corrections: open already, they only go to the one
        // named.
        if kind == .shape || kind == .color, let open = graphs.effectDesign, open.kind == kind, open.clipID == clipID {
            effectsState.select(effect: kind.firstPick(in: found.clip, designing: worked ?? open.effectID, picked: picked))
            graphs.designerCard?.focus()
            return
        }
        graphs.update(project: project)
        effectsState.showUpTo = nil
        let selected = TimelineSelection(timelineID: timelineID, layerID: found.layer.id, timelineClipID: clipID)
        let selects = selection != selected
        if selects { selection = selected }
        let stored = liveShown, key = KeyframeDesignerKey(timelineID: timelineID, clipID: clipID)
        func settings(of shown: UUID) -> EffectsPanel {
            EffectsPanel(
                project: Binding(get: { [graphs] in _ = graphs.project; return stored.read() }, set: { stored.write($0) }),
                timelineID: timelineID, selection: selected, playhead: playhead, state: effectsState,
                onSeek: { time in scrub(to: time) }, onSelectTransition: { _ in }, playback: playback, onlyEffect: shown,
                controlWidth: kind == .shape ? ShapeDesigner<EffectsPanel>.controlWidth : EffectsPanelMetrics.labelWidth,
                sceneTracks: { [analysis] in analysis.tracks }
            )
        }
        let shows = graphs.showEffectDesigner(kind, key, effect: worked) { effectID, _ in
            Group {
                switch kind {
                case .text:
                    TextDesigner(hud: graphs, key: key, textID: effectID, effects: effectsState, playhead: playhead, settings: settings)
                case .shape:
                    ShapeDesigner(hud: graphs, key: key, effects: effectsState, canvas: canvas, playhead: playhead, settings: settings)
                case .waveform:
                    WaveformDesigner(hud: graphs, key: key, waveID: effectID, effects: effectsState, settings: settings)
                case .color:
                    ColorDesigner(hud: graphs, key: key, colorID: effectID, effects: effectsState, canvas: canvas, settings: settings)
                }
            }
            .environment(graphs)
            .environment(activePanel)
        }
        guard shows, let effectID = graphs.effectDesign?.effectID else { return }
        graphs.designerCard?.liveFrame = viewerFrame
        graphs.designerCard?.assetsFrame = kind == .shape ? browserFrame : .null
        activePanel.current = .viewer
        let first = kind.firstPick(in: found.clip, designing: effectID, picked: picked)
        if selects { effectsState.open(effect: first, on: selected) } else { effectsState.select(effect: first) }
        if kind == .shape { canvas.shapePicks.click(first) } else { canvas.shapePicks.clear() }
        let frame = timeline?.frameDuration ?? .zero
        if playhead.time < found.clip.startOffset || playhead.time >= found.clip.endOffset {
            scrub(to: playhead.time < found.clip.startOffset ? found.clip.startOffset : CMTimeSubtract(found.clip.endOffset, frame))
        }
    }

    /// The Transition Designer on the transition at an end of a clip: the
    /// one named, or picked on the timeline, or the one there is. Open on
    /// the clip already, it only turns to that one.
    private func openTransitionDesigner(onClip clipID: UUID, edge named: TransitionEdge?) {
        let picked = named ?? (selection?.timelineClipID == clipID ? selection?.transitionEdge : nil)
        guard let found = project.clipAndLayer(clipID, in: timelineID), let edge = found.clip.designedTransition(picked: picked) else { return }
        guard projectState?.lockedClipIDs.contains(clipID) != true else {
            projectState?.onRefused(.lockedClip)
            return
        }
        graphs.update(project: project)
        effectsState.showUpTo = nil
        let selected = TimelineSelection(timelineID: timelineID, layerID: found.layer.id, timelineClipID: clipID, transitionEdge: edge)
        if selection != selected { selection = selected }
        let key = KeyframeDesignerKey(timelineID: timelineID, clipID: clipID)
        let shows = graphs.showTransitionDesigner(key, edge: edge) { _ in
            TransitionDesigner(hud: graphs, key: key, canvas: canvas, sceneTracks: { [analysis] in analysis.tracks })
                .environment(graphs)
                .environment(activePanel)
        }
        guard shows else { return }
        graphs.designerCard?.liveFrame = viewerFrame
        activePanel.current = .viewer
        // Where there is something of it to see.
        if let span = project.transitionSpan(at: edge, of: clipID, in: timelineID), playhead.time < span.start || playhead.time >= span.end {
            scrub(to: timeline?.snappedToFrame(span.middle) ?? span.middle)
        }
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

    /// Puts clips of the bin on a new layer of the open timeline, back to
    /// back from its start, as Add to Timeline in the browser puts clips.
    private func useBinClips(_ ids: [UUID]) {
        let pieces = project.binPieces(ids)
        guard !pieces.isEmpty else { return }
        place(pieces, onLayer: nil, at: .zero, newLayer: nil, takingFromBin: ids)
    }

    private var editor: some View {
        GeometryReader { geometry in
            let maxTimelineHeight = max(minTimelineHeight, geometry.size.height - minTopAreaHeight - openBinMinHeight)
            let resolvedTimelineHeight = CGFloat(timelineHeight).clamped(between: minTimelineHeight, and: maxTimelineHeight)
            let binRoom = geometry.size.height - minTopAreaHeight - resolvedTimelineHeight

            VStack(spacing: 0) {
                TimelineHeaderBar(
                    project: shown, timelineID: Binding(get: { timelineID }, set: { selectTimeline($0) }),
                    trail: trail, onLeaveTo: { leaveTimeline(to: $0) },
                    projectName: projectName, projectSize: projectSize,
                    musicUse: MusicUsePicker(project: stored, view: musicView) { [uses, timelineID] in
                        uses.show(timelineID, through: $0)
                    }
                ) {
                    headerActions
                }
                .disabled(designsOnPicture || patternSession != nil)

                HStack(spacing: 0) {
                    library()
                        // For the Generators tab, which starts a clip at
                        // the playhead; read as it acts, not as it draws.
                        .environment(playhead)
                        .frame(width: CGFloat(PanelResizeHandle.clamped(
                            browserWidth, min: Self.browserMinWidth, max: browserMaxWidth(in: geometry.size.width)
                        )))
                        .editorPanel(.browser, activePanel)
                        .overlay(alignment: .trailing) {
                            PanelResizeHandle(
                                width: $browserWidth, minWidth: Self.browserMinWidth,
                                maxWidth: browserMaxWidth(in: geometry.size.width), edge: .trailing,
                                help: "Drag to resize the browser"
                            )
                        }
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
                        VStack(spacing: 0) {
                            // The tabs name the panel, so neither panel
                            // has a title row of its own; the effects
                            // panel's one control rides on the tab bar.
                            PanelTabBar(
                                tabs: SidePanelTab.allCases, selection: $sideTab, title: \.title,
                                onClose: { showsSidePanel = false }, closeHelp: "Hide the inspector and effects"
                            ) {
                                if sideTab == .effects {
                                    Toggle(isOn: $showsKeyframeLanes) { Image(systemName: "timeline.selection") }
                                        .toggleStyle(.icon)
                                        .help(showsKeyframeLanes ? "Hide the keyframe timeline" : "Show the keyframe timeline")
                                        .accessibilityLabel("Keyframe timeline")
                                        .accessibilityValue(showsKeyframeLanes ? "Shown" : "Hidden")
                                }
                            }
                            switch sideTab {
                            case .inspector:
                                InspectorPanel(
                                    project: shown,
                                    timelineID: timelineID,
                                    selection: selection,
                                    info: selectedInfo,
                                    timelineClip: selectedTimelineClip,
                                    playhead: playhead,
                                    onSeek: { time in scrub(to: time) },
                                    onDeleteSelection: { selection = nil },
                                    sceneTracks: { [analysis] in analysis.tracks }
                                )
                            case .effects:
                                EffectsPanel(
                                    project: shown,
                                    timelineID: timelineID,
                                    selection: selection,
                                    playhead: playhead,
                                    state: effectsState,
                                    onSeek: { time in scrub(to: time) },
                                    onSelectTransition: { edge in selectTransition(at: edge) },
                                    playback: playback,
                                    sceneTracks: { [analysis] in analysis.tracks },
                                    onEditTransition: { edge in
                                        selectTransition(at: edge)
                                        sideTab = .inspector
                                    }
                                )
                            }
                        }
                        .frame(width: CGFloat(PanelResizeHandle.clamped(
                            sideWidth.wrappedValue, min: sideMinWidth, max: sideMaxWidth(in: geometry.size.width)
                        )))
                        .editorPanel(.sidePanel, activePanel)
                        .overlay(alignment: .leading) {
                            PanelResizeHandle(
                                width: sideWidth, minWidth: sideMinWidth, maxWidth: sideMaxWidth(in: geometry.size.width),
                                edge: .leading, help: sideTab == .effects ? "Drag to resize the effects panel" : "Drag to resize the inspector"
                            )
                        }
                        .grooved(.leading)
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
                        if patternSession != nil, PatternDesignerSettings.fit(in: geometry.size.width - (showsEffectsLibrary ? libraryWidth(in: geometry.size.width) : 0)) {
                            PatternDesignerSettings(project: shown, timelineID: timelineID, playhead: playhead) { scrub(to: $0) }
                        }
                        if showsMeter, hasSound {
                            AudioMeterView(playback: playback)
                                .frame(width: AudioMeterView.columnWidth)
                                .grooved(.leading)
                                .transition(.move(edge: .trailing))
                        }
                        if showsEffectsLibrary {
                            EffectsLibrary(
                                project: shown, timelineID: timelineID, selection: selection,
                                state: effectsState, tab: $effectsLibraryTab, onClose: { showsEffectsLibrary = false }
                            )
                            .frame(width: libraryWidth(in: geometry.size.width))
                            .editorPanel(.effectsLibrary, activePanel)
                            .overlay(alignment: .leading) {
                                PanelResizeHandle(
                                    width: Binding(
                                        get: { Double(libraryWidth(in: geometry.size.width)) }, set: { effectsLibraryWidth = $0 }
                                    ),
                                    minWidth: Self.libraryMinWidth, maxWidth: libraryMaxWidth(in: geometry.size.width),
                                    edge: .leading, help: "Drag to resize the effects library"
                                )
                            }
                            .grooved(.leading)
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
            newObjects.addToDesign = { [graphs, canvas, effectsState, activePanel] shape in
                guard let design = graphs.effectDesign, design.kind == .shape, let timeline = graphs.project.timeline(holdingClip: design.clipID) else { return }
                ShapeDesignActions(
                    hud: graphs, key: KeyframeDesignerKey(timelineID: timeline.id, clipID: design.clipID), canvas: canvas, effects: effectsState
                ).add(shape)
                // On to working on what was added.
                activePanel.current = .sidePanel
                graphs.designerCard?.focus()
            }
            newObjects.deselectInDesign = { [graphs, canvas, effectsState] in
                guard graphs.effectDesign?.kind == .shape else { return }
                canvas.shapePicks.clear()
                effectsState.select(effect: nil)
            }
            canvas.follow(playhead: playhead, effects: effectsState, select: { selection.wrappedValue = $0 })
            effectsState.paintWithBrush = { [weak canvas = canvas, weak effectsState = effectsState] _, effectID in
                effectsState?.select(effect: effectID)
                canvas?.paintWithBrush()
            }
            trail = project.containingTimelines(of: timelineID)
            playhead.liveTime = { [playback] in playback.isPlaying ? playback.player.currentTime() : nil }
            graphs.onSeek = { time in scrub(to: time) }
            graphs.onTogglePlayback = { playback.togglePlayback() }
            graphs.playback = playback
            graphs.undoManager = undoManager
            graphs.projectState = projectState
            graphs.history = history
            graphs.windowID = windowID
        }
        .onChange(of: musicView, initial: true) { _, _ in
            let project = shown
            graphs.onEdit = { change in change(&project.wrappedValue) }
        }
        .onChange(of: designing, initial: true) { _, designing in canvas.designing = designing }
        .onChange(of: undoManager) { _, _ in connectGraphsUndo() }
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
            park(timelineID)
            graphs.closeAll()
            // These hold this surface, whose state holds them: kept, they
            // would keep it, and the project, alive.
            timelineHost.surface = nil
            stillReimport.run = { _ in }
            effectsState.drawWithPen = nil
            effectsState.paintWithBrush = nil
            graphs.onEdit = { _ in }
            graphs.onSeek = { _ in }
            graphs.onTogglePlayback = {}
            graphs.projectState = nil
            graphs.history = nil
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
        .onChange(of: graphs.maskDesignRequest) { _, request in
            if let request, request.key.timelineID == timelineID { openMaskDesigner(onClip: request.key.clipID, mask: request.mask) }
        }
        .onChange(of: graphs.effectDesignRequest) { _, request in
            if let request, request.key.timelineID == timelineID {
                openEffectDesigner(request.kind, onClip: request.key.clipID, effect: request.effect)
            }
        }
        .onChange(of: graphs.transitionDesignRequest) { _, request in
            if let request, request.key.timelineID == timelineID { openTransitionDesigner(onClip: request.key.clipID, edge: request.edge) }
        }
        .onChange(of: timelineID) { oldValue, newValue in
            if patternDesign?.mode.timelineID == newValue {
                trailBeforeDesigner = (oldValue, trail)
                trail = project.containingTimelines(of: newValue)
            } else if let before = trailBeforeDesigner, before.timelineID == newValue {
                // Back where it was, through the clips it was reached by.
                trail = before.trail
                trailBeforeDesigner = nil
            } else if newValue != trailTarget {
                trail = project.containingTimelines(of: newValue)
                uses.show(newValue, through: nil)
            }
            trailTarget = nil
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
        return place(dropped.pieces, onLayer: layerID, at: time, newLayer: newLayer, takingFromBin: dropped.binClipIDs)
    }

    /// Files dragged in from the Finder are imported into the library, then
    /// placed whole as media dropped there would be. A kind they don't all
    /// suit gives way to each file's own.
    fileprivate func dropFiles(_ urls: [URL], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?) {
        let timelineID = timelineID
        activePanel.current = .timeline
        // SVG files are drawn where they land, as shape layers, and don't
        // go into the library (docs/graphic-layers.md, "SVG").
        let vectors = MediaImportFlow.vectorFiles(urls)
        if !vectors.isEmpty { dropVectors(vectors, onLayer: layerID, end: newLayer?.end ?? .top, at: time) }
        let urls = urls.filter { !vectors.contains($0) }
        guard !urls.isEmpty else { return }
        Task {
            guard let imported = await MediaImportFlow.importDropped(
                urls, packageURL: renderer?.packageURL, project: shown, imports: imports, onError: { dropError = $0 }
            ) else { return }
            let pieces = imported.map { MediaPiece(assetID: $0.id, start: .zero, end: $0.duration) }
            // Another timeline opened meanwhile: the files stay in the
            // library rather than landing on one no longer shown (and
            // taking the selection from the one that is).
            guard (shownTimelineID ?? timelineID) == timelineID else { return }
            if !place(pieces, onLayer: layerID, at: time, newLayer: newLayer), newLayer != nil {
                place(pieces, onLayer: nil, at: time, newLayer: nil)
            }
        }
    }

    private func reimportAsVideo(_ assetID: UUID) {
        Task {
            await MediaImportFlow.reimportAsVideo(
                assetID, packageURL: renderer?.packageURL, project: shown, imports: imports, onError: { dropError = $0 }
            )
        }
    }

    /// Each SVG file read, as a clip drawing it at `time`: the first on
    /// `layerID` where it can go there, the rest each on a new layer at the
    /// top, or the bottom. The last made is selected.
    private func dropVectors(_ urls: [URL], onLayer layerID: UUID?, end: LayerEnd, at time: CMTime) {
        let timelineID = timelineID
        Task {
            let (arts, message) = await MediaImportFlow.readVectors(urls)
            if let message { dropError = message }
            guard (shownTimelineID ?? timelineID) == timelineID else { return }
            var last: (layerID: UUID, clipID: UUID)?
            for (index, art) in arts.enumerated() {
                let made = if index == 0, let layerID {
                    project.addVectorArt(art, to: timelineID, onLayer: layerID, at: time)
                } else {
                    project.addVectorLayer(
                        art, to: timelineID, at: end == .bottom ? project.timeline(id: timelineID)?.layers.count ?? 0 : 0, from: time
                    )
                }
                last = made ?? last
            }
            if let last { selection = TimelineSelection(timelineID: timelineID, layerID: last.layerID, timelineClipID: last.clipID) }
        }
    }

    /// Puts pieces on the timeline and selects the first new clip. Those
    /// that were `binClipIDs` of the clip bin leave it in the same step, so
    /// one Undo puts them back; none do when they couldn't be placed.
    @discardableResult
    private func place(
        _ pieces: [MediaPiece], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?, takingFromBin binClipIDs: [UUID] = []
    ) -> Bool {
        var firstClip: (layerID: UUID, clipID: UUID)?
        var edited = project
        if let layerID, let added = edited.addPieces(pieces, intoLayer: layerID, in: timelineID, at: time, mutingSound: mutesAddedSound),
           let clipID = added.first {
            firstClip = (layerID, clipID)
        } else if let result = edited.addPieces(pieces, intoTimeline: timelineID, at: time, kind: newLayer?.kind, end: newLayer?.end ?? .top, mutingSound: mutesAddedSound),
                  let clipID = result.clipIDs.first {
            firstClip = (result.layerID, clipID)
        }
        guard let firstClip else {
            RefusalNotice.shared.tellIfSound(pieces, refusedBy: timelineID, in: project)
            return false
        }
        edited.takeFromBin(binClipIDs)
        project = edited
        selection = TimelineSelection(timelineID: timelineID, layerID: firstClip.layerID, timelineClipID: firstClip.clipID)
        return true
    }

    /// What the timeline asks for, as its closures did one by one.
    fileprivate func handle(_ action: TimelineAction) {
        switch action {
        case .scrub(let time):
            scrub(to: time)
        case .selectClip(let layerID, let clip):
            selection = TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clip.id)
        case .renameLayer(let layerID, let name):
            project.renameLayer(layerID, in: timelineID, to: name)
        case .moveLayer(let layerID, let offset):
            project.moveLayer(layerID, in: timelineID, by: offset)
        case .moveLayerTo(let layerID, let position):
            project.moveLayer(layerID, in: timelineID, toPositionInKind: position)
        case .moveClip(let layerID, let clipID, let targetLayerID, let newStart):
            placeClips { $0.moveClip(clipID, in: timelineID, layer: layerID, onto: targetLayerID, to: newStart) }
            if let targetLayerID, selection?.timelineClipID == clipID,
               project.timeline(id: timelineID)?.layer(id: targetLayerID)?.clips.contains(where: { $0.id == clipID }) == true {
                selection?.layerID = targetLayerID
            }
        case .moveClipToNewLayer(let layerID, let clipID, let place, let start):
            if let newLayer = placeClips({ $0.moveClipToNewLayer(clipID, in: timelineID, layer: layerID, kind: place.kind, end: place.end, at: start) }),
               selection?.timelineClipID == clipID {
                selection?.layerID = newLayer
            }
        case .applyJointEdit(let layerID, let clipID, let edit):
            project.applyJointEdit(edit, at: clipID, in: timelineID, layer: layerID, sceneTracks: analysis.tracks)
        case .trimClipStart(let layerID, let clipID, let newTrimStart):
            placeClips { $0.trimClipStart(clipID, in: timelineID, layer: layerID, to: newTrimStart, sceneTracks: analysis.tracks) }
        case .trimClipEnd(let layerID, let clipID, let newTrimEnd):
            placeClips { $0.trimClipEnd(clipID, in: timelineID, layer: layerID, to: newTrimEnd, sceneTracks: analysis.tracks) }
        case .retimeClip(let layerID, let clipID, let edge, let time):
            placeClips { $0.retimeClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time) }
        case .loopClip(let layerID, let clipID, let edge, let time):
            placeClips { $0.loopClip(clipID, in: timelineID, layer: layerID, edge: edge, to: time) }
        case .setIteration(let layerID, let clipID, let length):
            placeClips { $0.setIteration(of: clipID, in: timelineID, layer: layerID, lasting: length, sceneTracks: analysis.tracks) }
        case .editVolume(let layerID, let change):
            project.editVolume(of: layerID, in: timelineID, change)
        case .setTransition(let layerID, let clipID, let kind, let edge):
            project.setTransition(kind, at: edge, of: clipID, in: timelineID, layer: layerID, sceneTracks: analysis.tracks)
        case .removeTransition(let layerID, let clipID, let edge):
            project.removeTransition(at: edge, of: clipID, in: timelineID, layer: layerID)
        case .selectTransition(let layerID, let clip, let edge):
            selection = TimelineSelection(timelineID: timelineID, layerID: layerID, timelineClipID: clip.id, transitionEdge: edge)
        case .setTransitionCurve(let layerID, let clipID, let edge, let curve):
            project.setTransitionCurve(curve, at: edge, of: clipID, in: timelineID, layer: layerID)
        case .setTransitionDuration(let layerID, let clipID, let edge, let duration):
            project.setTransitionDuration(duration, at: edge, of: clipID, in: timelineID, layer: layerID, sceneTracks: analysis.tracks)
        case .detachAudio(let layerID, let clipIDs):
            project.detachAudio(of: clipIDs, in: timelineID, layer: layerID)
        case .selectLayer:
            selection = nil
        case .openTimeline(let id, let clipID):
            enterTimeline(id, from: clipID)
        case .deleteClip(let layerID, let clipID):
            project.deleteClip(clipID, in: timelineID, layer: layerID)
            selection = nil
        case .deleteLayer(let layerID):
            project.deleteLayer(layerID, in: timelineID)
            if selection?.layerID == layerID { selection = nil }
        case .bladeClip(let layerID, let clipID, let time):
            project.split(clipID, in: timelineID, layer: layerID, atTimelineTime: time)
        case .slipClip(let layerID, let clipID, let delta):
            placeClips { $0.slipClip(clipID, in: timelineID, layer: layerID, by: delta, sceneTracks: analysis.tracks) }
        case .trimEdit(let layerID, let clipID, let edit, let delta):
            placeClips { $0.applyTrimEdit(edit, of: clipID, in: timelineID, layer: layerID, by: delta, sceneTracks: analysis.tracks) }
        case .trimPreview(let clip, let frames):
            showTrimPreview(of: clip, frames: frames)
        case .cutPreview(let outgoing, let incoming):
            trimPreview.showCut(
                outgoing: outgoing.flatMap(trimPreviewFrames)?.last, incoming: incoming.flatMap(trimPreviewFrames)?.first
            )
        case .editProject(let change):
            placeClips(change)
        case .setShowsEffects(let on):
            if on { showsSidePanel = true; sideTab = .effects } else { sideTab = .inspector }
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
        guard patternDesign?.showsLastFrame == true, patternSession != nil, let timeline, timeline.duration > .zero, !timeline.isOnePicture,
              let preview = nestedPreviews.preview(of: timelineID)
        else { return }
        let last = CMTimeMaximum(.zero, CMTimeSubtract(timeline.duration, timeline.frameDuration))
        trimPreview.show(.timeline(preview), first: .zero, last: last, labelFirst: .zero, labelLast: last, labelFrameRate: timeline.frameRate)
    }

    private func connectGraphsUndo() {
        graphs.undoManager = patternSession?.undoManager ?? undoManager
    }

    /// Shows a slipped clip's first and last frames over the viewer, or the
    /// frame at the edge being trimmed, or stops with nil. Only clips with
    /// pictures from a file, and nested timelines, have frames; a nested
    /// timeline's are its own, timed in its frames.
    private func showTrimPreview(of clip: TimelineClip?, frames: TrimPreviewFrames) {
        guard let clip else {
            trimPreview.clear()
            showLastFrame()
            return
        }
        guard let (first, last) = trimPreviewFrames(of: clip) else { return trimPreview.clear() }
        trimPreview.show(
            first.source, first: first.time, last: last.time, labelFirst: first.label, labelLast: last.label,
            labelFrameRate: first.labelFrameRate, frames: frames
        )
    }

    /// The first and last frames a clip plays; nil for one without.
    private func trimPreviewFrames(of clip: TimelineClip) -> (first: TrimPreviewFrame, last: TrimPreviewFrame)? {
        guard let timeline else { return nil }
        let finalFrame = CMTimeMaximum(clip.trimStart, CMTimeSubtract(clip.trimEnd, timeline.frameDuration))
        // Backwards, the clip starts on its trim's last frame.
        let (first, last) = clip.isReversed ? (finalFrame, clip.trimStart) : (clip.trimStart, finalFrame)
        switch clip.source {
        case .media(let mediaID):
            guard let media = project.mediaClip(id: mediaID), media.kind == .video, let url = media.url else { return nil }
            let fold = clip.sourceFold(in: media)
            func frame(_ time: CMTime) -> TrimPreviewFrame {
                TrimPreviewFrame(source: .file(url), time: media.fileTime(forSourceTime: fold?.nearest(time) ?? time), label: time)
            }
            return (frame(first), frame(last))
        case .timeline(let nestedID):
            guard let preview = nestedPreviews.preview(of: nestedID) else { return nil }
            // A pattern's picture there, which goes on past its end.
            let fold = project.sourceFold(of: clip), isStill = project.isStillPattern(clip)
            let rate = project.timeline(id: nestedID)?.frameRate
            func frame(_ time: CMTime) -> TrimPreviewFrame {
                TrimPreviewFrame(source: .timeline(preview), time: isStill ? .zero : fold?.nearest(time) ?? time, label: time, labelFrameRate: rate)
            }
            return (frame(first), frame(last))
        default:
            return nil
        }
    }

    /// Selects the transition at an end of the clip selected.
    private func selectTransition(at edge: TransitionEdge) {
        guard let selection else { return }
        self.selection = TimelineSelection(
            timelineID: selection.timelineID, layerID: selection.layerID, timelineClipID: selection.timelineClipID, transitionEdge: edge
        )
    }

    /// Scrubbing moves the shared playhead and seeks the player directly —
    /// the player always shows the whole composited timeline (every layer
    /// stacked together), not just one selected clip, so no per-clip time
    /// translation is needed here.
    private func scrub(to time: CMTime) {
        renderer?.noteActivity()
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
            if nested.isPattern { return patternDesign.open(nestedID) }
        }
        uses.enter(nestedID, from: clipID, in: timelineID, of: stored)
        trail.append(timelineID)
        trailTarget = nestedID
        selectTimeline(nestedID)
    }

    /// Goes back out to a timeline on the trail, and drops it and what is
    /// after it.
    private func leaveTimeline(to index: Int) {
        guard trail.indices.contains(index) else { return }
        let target = trail[index]
        trail = Array(trail[..<index])
        trailTarget = target
        selectTimeline(target)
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

/// What the area beside the viewer shows.
enum SidePanelTab: String, CaseIterable, Identifiable {
    case inspector, effects

    var id: Self { self }

    var title: String {
        switch self {
        case .inspector: "Inspector"
        case .effects: "Effects"
        }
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

/// A draggable divider that lets the timeline's height be resized relative
/// to the viewer/inspector area above it — previously fixed, splitting the
/// window roughly in half regardless of how much space the timeline needed.
///
/// A click on it, a press that doesn't move, opens and closes the clip bin,
/// the drawer behind it (docs/clip-bin.md).
struct TimelineResizeHandle: View {
    @Binding var height: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var isBinOpen = false
    /// How many clips are in the bin, which VoiceOver says.
    var binCount = 0
    let onClick: () -> Void

    @State private var dragStartHeight: CGFloat?
    /// Whether the press has gone far enough to be a drag; from then on it
    /// is one, also back where it began.
    @State private var hasMoved = false
    /// How far a press goes before it resizes, as a filmstrip's before it
    /// drags: a click's few stray points don't.
    static let dragThreshold: CGFloat = 3
    /// How far VoiceOver's adjust moves it.
    private static let step: CGFloat = 40
    /// True while the drag lasts, however it ends. A drag cancelled (the
    /// app put away mid-drag) never calls `onEnded`; this is reset then
    /// too, and clears what the drag kept, so the next drag doesn't start
    /// from the old height.
    @GestureState private var isDragging = false
    @State private var isHovering = false

    private var isActive: Bool { isHovering || dragStartHeight != nil }

    var body: some View {
        // A grip rather than a bare line: the seam between the viewer and
        // the timeline is the one divider in the window that moves, so it
        // says so.
        ZStack {
            Design.Surface.raised.color
            Capsule()
                .fill(isActive ? Design.textSecondary : Design.textTertiary.opacity(0.55))
                .frame(width: isActive ? 44 : 28, height: 3)
        }
        .frame(height: 9)
        .overlay(alignment: .top) { Design.hairline.frame(height: 1) }
        .overlay(alignment: .bottom) { Design.hairline.frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .editorAnimation(Design.Motion.select, value: isActive)
        .pointerStyle(.rowResize)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($isDragging) { _, dragging, _ in dragging = true }
                .onChanged { value in
                    let start = dragStartHeight ?? height
                    if dragStartHeight == nil {
                        dragStartHeight = height
                        hasMoved = false
                    }
                    if hypot(value.translation.width, value.translation.height) >= Self.dragThreshold { hasMoved = true }
                    guard hasMoved else { return }
                    resize(to: start - value.translation.height)
                }
                .onEnded { _ in
                    dragStartHeight = nil
                    if !hasMoved { onClick() }
                }
        )
        // `hasMoved` is left for `onEnded`, whichever comes first.
        .onChange(of: isDragging) { _, dragging in
            if !dragging { dragStartHeight = nil }
        }
        .help(isBinOpen ? "Drag to resize the timeline. Click to close the clip bin." : "Drag to resize the timeline. Click to open the clip bin.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline height and clip bin")
        .accessibilityValue("\(Int(height)) points, clip bin \(isBinOpen ? "open" : "closed"), \(binCount == 1 ? "1 clip" : "\(binCount) clips") in it")
        .accessibilityHint("Press to open or close the clip bin; adjust to resize the timeline")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onClick)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: resize(to: height + Self.step)
            case .decrement: resize(to: height - Self.step)
            @unknown default: break
            }
        }
    }

    private func resize(to tall: CGFloat) {
        height = min(maxHeight, max(minHeight, tall))
    }
}

/// The key of the project at the last step of a held drag, kept rather
/// than worked out again at the next (`TimelineEditorSurface.drawHeld`).
/// Not observed: nothing drawn reads it.
@MainActor
private final class LastHeld {
    var key: CompositionKey?
}

/// Follows a value drag held to one side of the project (see
/// `ProjectState`) for the surface. Only this reads `held`, so a step of
/// the drag runs this body rather than the surface's.
private struct HeldDragFollower: View {
    let state: ProjectState
    /// Shows a step; returns whether the viewer drew it.
    let draw: (_ held: EditingProject, _ previous: EditingProject?) -> Bool
    /// The drag is no longer held: it ended, or was let go.
    let end: (_ drew: Bool) -> Void
    /// Whether the viewer drew any step of this drag.
    @State private var drew = false

    var body: some View {
        Color.clear
            .onChange(of: state.held) { previous, held in
                if let held {
                    if draw(held, previous) { drew = true }
                } else {
                    end(drew)
                    drew = false
                }
            }
    }
}
