import AppKit
import CoreMedia
import SwiftUI
import UniformTypeIdentifiers

struct TimelineView: View {
    let project: EditingProject
    let timeline: Timeline
    let timelineID: UUID
    let selection: TimelineSelection?
    let beatTracks: [UUID: BeatTrack]
    let beatClicks: BeatClickPlayer
    /// Read only by the playhead and its timecode while playing; see
    /// `LivePlayheadRail`.
    let playback: PlaybackModel
    /// Where the playhead is parked. It doesn't follow playback, which
    /// would redraw every layer on every tick; it catches up when playback
    /// stops. Not read as this body is built, or every step of the playhead
    /// would build the whole timeline again: the views that show it read it
    /// through `PlayheadReader`, and actions through `playheadTime`.
    let playhead: PlayheadState
    /// Carries out what the timeline asks for: its edits, and what it
    /// changes beyond itself (see `TimelineAction`).
    let host: any TimelineHost
    @Binding var showsEffectsLibrary: Bool
    @Binding var showsSidePanel: Bool
    /// Whether the effects panel is shown (`TimelineAction.setShowsEffects`
    /// shows or hides it).
    /// A value, not a binding: the binding the surface makes for it at each
    /// redraw counts as changed every time, and redrew the timeline twice
    /// per edit.
    let showsEffects: Bool
    @Binding var showsMeter: Bool
    /// What is selected in the effects panel, which gets the Delete key
    /// while it has something selected.
    let effectsState: EffectsPanelState
    /// A clip to zoom to and light up, from Find All (`TimelineClipFocus`).
    var focus: TimelineClipFocus? = nil

    /// Records takes onto the timeline from the header's record button.
    @State var recorder = AudioRecorder()
    @State var showingRecord = false
    @State var recordError: String?
    /// Why the last Add Freeze Frame failed, shown in an alert.
    @State var freezeFrameError: String?
    /// The timeline the take in progress was started in, which it lands
    /// in wherever the view has gone since.
    @State var recordingTimelineID: UUID?
    /// A stopped take is being kept and imported: no new one starts yet.
    @State var isSavingTake = false
    /// The take recording now, as closing and quitting find it
    /// (`TakesUnderWay`).
    @State var takeUnderWay: TakesUnderWay.Take?
    /// The window this timeline is in, for closing it to find its take.
    @State var hostWindow = WeakWindow()

    /// The zoom, the scroll and their edges, which only the tracks follow
    /// (see `TimelineViewportModel`).
    @State var viewportModel = TimelineViewportModel()
    /// Where each timeline was left, to show it zoomed and scrolled so again.
    @Environment(\.timelineViewMemory) var viewMemory
    @Environment(\.musicView) var musicView
    @Environment(NewObjects.self) var newObjects: NewObjects?
    /// The last layer made for a new object that was scrolled to.
    @State var shownNewLayerID: UUID?
    /// The last `focus` shown, so a redraw doesn't zoom to it again.
    @State var shownFocusID: UUID?
    /// The focus whose clip is lit, until its light has faded.
    @State var highlightedFocus: TimelineClipFocus?
    /// Layers showing their rows under their clips: a Sound or Music
    /// layer's volume, and the parameters its clips have put in the
    /// timeline (docs/parameter-rows.md).
    @State var volumeRevealed: Set<UUID> = []
    /// Whether keyframing a control puts it in the rows, and whether the
    /// rows are hidden for a compact timeline.
    @AppStorage(Preferences.addsKeyframedParameters) var addsKeyframedParameters = true
    @AppStorage(Preferences.hidesParameterRows) var hidesParameterRows = false
    /// U's or UU's filter over the parameter rows, while one is on.
    @State var parameterFilter: ParameterRowFilter?
    /// When U was last pressed, to tell UU from two presses.
    @State var lastParameterFilterPress: Date?
    /// Layers showing their video clips' linked audio.
    @State var audioRevealed: Set<UUID> = []
    /// Layers whose sound shows each channel apart: the clips of sound
    /// layers, or the linked audio lane of video layers.
    @State var channelsRevealed: Set<UUID> = []
    /// Which areas show, how they share the height, and each one's layer
    /// height (its vertical zoom).
    @AppStorage(Preferences.timelineAreaLayout) private var savedAreaLayout = TimelineAreaLayout()
    /// The saved layout, without the areas this timeline doesn't have.
    var areaLayout: TimelineAreaLayout {
        get {
            var layout = savedAreaLayout
            layout.absent = timeline.absentAreas
            layout.isOnePicture = timeline.isOnePicture
            return layout
        }
        nonmutating set { savedAreaLayout = newValue }
    }
    /// Whether to offer what is about sound: in a pattern, only while its
    /// footage has some.
    private var hasSound: Bool { project.offersSound(timeline) }
    private var areaLayoutBinding: Binding<TimelineAreaLayout> { Binding(get: { areaLayout }, set: { areaLayout = $0 }) }
    /// The layout while a boundary drag, the layer height slider or a
    /// vertical pinch is under way, written to `areaLayout` (and so to the
    /// defaults) once, when it ends; nil otherwise.
    @State var liveAreaLayout: TimelineAreaLayout?
    /// Whether the layer height slider is being dragged. A change without a
    /// drag (VoiceOver, the keyboard) has no end to wait for.
    @State private var isDraggingLayerHeight = false

    /// The layout as shown: the one a gesture is changing, if any.
    var shownAreaLayout: TimelineAreaLayout { liveAreaLayout ?? areaLayout }

    /// Keeps what a gesture did to the layout, now that it has ended.
    func commitLiveAreaLayout() {
        guard let liveAreaLayout else { return }
        areaLayout = liveAreaLayout
        self.liveAreaLayout = nil
    }
    /// How wide the column of layer names is (`NamesColumnWidths`), and the
    /// widths while its edge is dragged, saved once when that ends.
    @AppStorage(Preferences.timelineNamesWidth) var savedNamesWidth = Double(NamesColumnWidths.defaultNames)
    @AppStorage(Preferences.timelineRowNamesWidth) var savedRowNamesWidth = Double(NamesColumnWidths.defaultRows)
    @State var liveNamesColumn: NamesColumnWidths?
    /// Area heights when a drag of the boundary between two areas began.
    @State var boundaryDragStart: [LayerKind: CGFloat]?
    @State var geometryStore = TimelineGeometryStore()
    /// The editor's active panel; Delete goes to the effects panel only
    /// while it is the active one.
    @Environment(ActivePanel.self) var activePanel: ActivePanel?
    /// The clip skimmed in the browser, which J, K and L play meanwhile.
    @Environment(BrowserSkim.self) var skim: BrowserSkim?
    @State var autoScroll = TimelineAutoScroll()
    /// Each area's up-and-down scrolling while a drag holds the pointer at
    /// its top or bottom (`EdgeAutoScroll`).
    @State var areaScrollers = Dictionary(uniqueKeysWithValues: LayerKind.allCases.map { ($0, EdgeAutoScroll()) })
    /// What the layer names column offers while a clip or media is dragged
    /// over it; nil otherwise.
    @State var newLayerHover: NewLayerHover?
    @State private var showingViewOptions = false
    @State private var showingNewShape = false
    /// The layer whose beats each timeline shows, kept between launches.
    /// Only layers that still have beats are offered, so a deleted layer
    /// simply stops matching and markers vanish.
    @AppStorage(Preferences.beatMarkerLayers) private var beatMarkerChoices = BeatMarkerChoices()
    private var chosenBeatLayerID: UUID? { beatMarkerChoices.layer(for: timelineID) }
    /// The chosen layer's markers, worked out again only when what they
    /// depend on changes. The view's body runs on every playback tick and
    /// scroll, and a long song has thousands of beats to collect and sort.
    @State var beatMarkers: [BeatMarker] = []
    /// Counts each time `beatMarkers` is worked out, for what is built
    /// from them (the snap targets) to tell they changed without comparing
    /// every beat. Read by `TimelineTrackSurface`, so not private.
    @State var beatMarkersVersion: UInt64 = 0
    /// The layer whose header is being dragged, and how far.
    @State var layerDrag: (id: UUID, dy: CGFloat)?
    /// The height of the layer being resized when the drag began.
    @State var layerResize: (id: UUID, startHeight: CGFloat)?
    /// The layer of a clip being dragged, drawn above the others so the
    /// clip stays visible over the layer it is moving to.
    @State var draggingClipLayerID: UUID?
    /// Clips moving aside for the clip being dragged, by layer.
    @State var pushedClips: (layerID: UUID, clips: [UUID: PushedClip])?
    /// The incoming clip of the joining transition whose footage is open.
    @State var expandedJoint: UUID?
    @State private var headerBarHeight: CGFloat = 32
    /// The layer selected by its header, for Delete. Selecting a clip clears it.
    @State var selectedLayerID: UUID?
    /// Clips picked together with a lasso, two or more (one is selected as
    /// a clip). Selecting anything else lets go of them.
    @State var groupSelection: Set<UUID> = []
    /// Where a script reads what is selected (`amv.selection`), in the
    /// project's own window; nil in a timeline window.
    @Environment(\.scriptWindow) var scriptWindow
    @Environment(\.projectHistory) var history
    @Environment(\.stillReimport) var stillReimport
    /// The clip last clicked or Command-clicked, where a Shift-click's
    /// range of clips begins.
    @State var selectionAnchor: UUID?
    /// Where the clips picked together are being dragged, for the rows
    /// to draw them there; nil when no group is being dragged.
    @State var groupMove: GroupMovePreview?
    /// The lasso being dragged across the tracks.
    @State var lasso: LassoDrag?
    /// Escape during the lasso, which puts the selection back.
    @State var lassoEscape = EscapableDrag()
    /// A press in the tracks, in window coordinates, which moves the
    /// playhead there if it comes up as a click rather than a drag.
    @State var playheadClick: CGPoint?
    /// A press in empty space with no lasso to begin, which lets go of what
    /// is selected if it comes up as a click.
    @State var emptyClick: CGPoint?
    /// Whether the lasso, let go, is fading out.
    @State var lassoFading = false
    @State var tool: TimelineTool = .arrow
    /// A tool's key while it is down, which may only borrow the tool.
    @State var toolHold: ToolHold?
    /// The edge or cut picked with the Trim tool, for the keys to move.
    @State var editPoint: EditPoint?
    /// The marker being named, and the name typed for it so far.
    @State var renamingMarker: PlacedMarker?
    @State var markerName = ""
    /// The sections selected in the lane under the ruler, by themselves or
    /// with `groupSelection`, which may then be of a single clip.
    @State var pickedSections = SelectionSet<UUID>()
    /// Whether the loop region is selected in its bar, for Delete.
    /// Selecting anything else lets go of it.
    @State var isLoopSelected = false
    @AppStorage(Preferences.snapping) var snapping = true
    /// Whether the view pages along with the playhead while playing.
    @AppStorage(Preferences.followsPlayhead) var followsPlayhead = true
    /// Whether the viewer shows the frame under the pointer as it moves
    /// over the timeline (`skim(atX:viewport:)`).
    @AppStorage(Preferences.timelineSkimming) private var skimming = true
    /// The surface's graph editor panels.
    @Environment(KeyframeGraphHUDs.self) var graphs: KeyframeGraphHUDs?
    @Environment(BeatMatchController.self) private var beatMatch: BeatMatchController?
    @Environment(MotionDesignController.self) var motionDesign: MotionDesignController?
    @Environment(PatternDesignController.self) var patternDesign: PatternDesignController?
    @Environment(\.editorWindowID) var windowID
    @Environment(RenderScheduler.self) var renderer: RenderScheduler?
    /// The playhead that drags snap to, brought up to date at each redraw
    /// (see `SnapTargets.playhead`).
    @State var snapPlayhead = LivePlayhead()
    /// Read for the layer volume row during a drag held to one side of the project.
    @Environment(ProjectState.self) var projectState: ProjectState?
    /// What edges snap to, read as a drag snaps: a row isn't redrawn when
    /// another layer's clips move, so it can't be handed them.
    @State var liveSnap = LiveSnapTargets()
    /// The project's structure and snap targets, kept until an edit.
    @State var derived = TimelineDerivedCache()

    /// How close, on screen, an edge must come to a target to snap to it.
    private let snapDistance: CGFloat = 8
    @AppStorage(Preferences.clickOnBeats) private var clickOnBeats = false
    @AppStorage(ClickToneSettings.frequencyKey) private var beatClickFrequency = ClickToneSettings.defaultFrequency
    @AppStorage(ClickToneSettings.volumeKey) private var beatClickVolume = ClickToneSettings.defaultVolume

    let rulerHeight: CGFloat = 28
    /// Two points: the groove between layers is a dark cut with a lit edge
    /// under it, which needs a row of pixels each. The header column and
    /// the track area both lay this out, so layer positions stay aligned.
    let separatorHeight: CGFloat = 2
    /// The edge of an area's layers a drag is past, which draws itself out
    /// and opens as a new layer's place.
    @State var layerEdge = LayerEdgeModel()
    /// A slim row under the layers that takes drops as a new layer.
    let newLayerRowHeight: CGFloat = 22
    /// None: the resize grip above sits directly on the timeline's own
    /// rail, so the two read as one edge rather than a seam with a gap.
    private let topPadding: CGFloat = 0
    let zoomStep: CGFloat = 1.5

    /// Only music is analyzed, so only Music layers are offered.
    private var beatLayerChoices: [(id: UUID, name: String)] {
        timeline.layers
            .filter { $0.kind == .music && project.layerHasBeats($0, tracks: beatTracks) }
            .map { (id: $0.id, name: project.displayName(of: $0, in: timeline)) }
    }

    /// Everything `EditingProject.beatMarkers` reads for the chosen layer,
    /// by version: the project's edit, and which beat track each asset has.
    private struct BeatMarkerKey: Equatable {
        var layerID: UUID?
        var editCount: UInt64
        var trackIDs: [UUID: UUID]
    }

    private var beatMarkerKey: BeatMarkerKey {
        BeatMarkerKey(layerID: chosenBeatLayerID, editCount: project.editCount, trackIDs: beatTracks.mapValues(\.id))
    }

    private var beatLayerSelection: Binding<UUID?> {
        Binding(
            get: { beatLayerChoices.contains { $0.id == chosenBeatLayerID } ? chosenBeatLayerID : nil },
            set: { beatMarkerChoices.choose($0, for: timelineID) }
        )
    }
    func viewport(width: CGFloat) -> TimelineViewport {
        viewportModel.viewport(durationSeconds: timeline.duration.seconds, frameRate: timeline.frameRate, width: width, isOnePicture: timeline.isOnePicture)
    }

    /// The viewport as last laid out, for actions that start outside the
    /// layout pass (buttons, keys, the slider).
    var currentViewport: TimelineViewport { viewport(width: viewportModel.trackAreaWidth) }

    /// Where an action at the playhead acts: where playing is while the
    /// player plays (`PlayheadState.actionTime`), on its frame, else where
    /// the playhead is parked. Paste, the shape button, easing and the
    /// rest acted at the parked time while ⌘B split at the playing one.
    var playheadTime: CMTime { timeline.snappedToFrame(playhead.actionTime) }

    /// Shows the frame under the pointer, at `x` in the timeline (the
    /// tracks start after the names column), without moving the playhead;
    /// ends the skim off the tracks, or with skimming off. See
    /// docs/audio.md, "Scrubbing".
    func skim(atX x: CGFloat?, viewport: TimelineViewport) {
        guard skimming, let x, x >= labelColumnWidth else {
            playback.endSkim()
            return
        }
        let seconds = viewport.seconds(atX: x - labelColumnWidth).clamped(between: 0, and: timeline.duration.seconds)
        playback.skim(to: timeline.snappedToFrame(CMTime(seconds: seconds, preferredTimescale: 600_000)))
    }

    /// Where the playhead is now: the player's time while it plays, which
    /// isn't on a frame, else the parked time. `playheadTime` is the same
    /// on its frame, for edits.
    var livePlayheadTime: CMTime {
        playback.isPlaying ? playback.player.currentTime() : playheadTime
    }

    /// Where the selected clips are tied to the music, by the song clip
    /// each holds on to, for the Music layers to mark on their songs.
    var selectedMusicMarks: [UUID: [CMTime]] {
        var ids = groupSelection
        if let selection, selection.timelineID == timelineID { ids.insert(selection.timelineClipID) }
        guard !ids.isEmpty else { return [:] }
        var marks: [UUID: [CMTime]] = [:]
        for layer in timeline.layers where layer.kind != .music {
            for clip in layer.clips where ids.contains(clip.id) {
                guard let music = clip.music, let song = timeline.song(following: music, near: clip.startOffset) else { continue }
                marks[song.id, default: []].append(song.timelineTime(forSourceTime: music.songTime))
            }
        }
        return marks
    }

    /// The clips picked together, for the effects panel: led by the one
    /// clicked last, or else the earliest on the topmost layer.
    private var pickedClips: EffectsPanelState.PickedClips? {
        guard groupSelection.count > 1 else { return nil }
        let lead = selectionAnchor.flatMap { groupSelection.contains($0) ? $0 : nil }
            ?? timeline.layers.lazy.compactMap { layer in layer.clips.first { groupSelection.contains($0.id) }?.id }.first
        return lead.map { EffectsPanelState.PickedClips(timelineID: timelineID, ids: groupSelection, lead: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Design.Space.step) {
                Text("Timeline")
                    .font(Design.Typeface.panelTitle)
                    .foregroundStyle(Design.textPrimary)
                    // Scripts read the lasso's clips as the selection.
                    .onChange(of: groupSelection, initial: true) { _, picked in scriptWindow?.groupSelection = picked }
                    // The effects panel shows one of the clips picked
                    // together and edits them all.
                    .onChange(of: pickedClips, initial: true) { _, picked in
                        if effectsState.pickedClips != picked { effectsState.pickedClips = picked }
                    }
                    // A parameter put in the timeline from the effects
                    // panel opens its layer's rows, so it shows.
                    .onChange(of: parameterRows) { old, new in
                        for (clipID, keys) in new.picked where !keys.isSubset(of: old.picked[clipID] ?? []) {
                            if let layer = timeline.layers.first(where: { $0.clips.contains { $0.id == clipID } }) { volumeRevealed.insert(layer.id) }
                        }
                    }
                    // Turned off, adding keyframed parameters leaves the
                    // rows already shown.
                    .onChange(of: addsKeyframedParameters) { _, adds in
                        guard !adds, let store = viewMemory?.parameterRows else { return }
                        for timeline in project.timelines {
                            store.change(timeline.id) { $0.keepKeyframedRows(of: timeline.layers.flatMap(\.clips)) }
                        }
                    }
                TimelineToolPicker(current: tool, tool: $tool)
                    .equatable()
                if let parameterFilter {
                    Button {
                        self.parameterFilter = nil
                    } label: {
                        Label(parameterFilter.note, systemImage: "xmark.circle.fill")
                            .font(Design.Typeface.label)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Design.accent)
                    .help("Showing only these parameters' rows; press U or Escape to go back to the rows picked")
                    .accessibilityLabel("\(parameterFilter.note), on")
                    .accessibilityHint("Shows the rows picked again")
                }
                Spacer()
                if !timeline.isOnePicture {
                    PlayheadReader(playhead: playhead) { parked in
                        PlayheadTimecode(playback: playback, parked: parked, frameRate: timeline.frameRate)
                    }
                }
                TimelineHeaderZoomSliders(
                    timeline: self,
                    vertical: Binding(
                        get: { shownAreaLayout.shownLayerHeightFraction },
                        set: {
                            var layout = liveAreaLayout ?? areaLayout
                            layout.setShownLayerHeightFraction($0)
                            if isDraggingLayerHeight { liveAreaLayout = layout } else { areaLayout = layout }
                        }
                    ),
                    onEditingChanged: { editing in
                        isDraggingLayerHeight = editing
                        if !editing { commitLiveAreaLayout() }
                    }
                )
                // Grouped by what they act on: the view, editing, then
                // which panels are open.
                HStack(spacing: 2) {
                    if !timeline.isOnePicture {
                        Button { zoomAroundPlayhead(by: 1 / zoomStep) } label: { Image(systemName: Design.Symbol.zoomOut) }
                            .help("Zoom out (-)")
                            .accessibilityLabel("Zoom out")
                        Button { zoomAroundPlayhead(by: zoomStep) } label: { Image(systemName: Design.Symbol.zoomIn) }
                            .help("Zoom in (=)")
                            .accessibilityLabel("Zoom in")
                    }
                    Button {
                        showingViewOptions = true
                    } label: {
                        Image(systemName: Design.Symbol.viewOptions)
                    }
                    .help("View options")
                    .accessibilityLabel("View options")
                    .popover(isPresented: $showingViewOptions) {
                        ViewOptionsPopover(
                            zoomFraction: zoomFractionBinding, onFit: fitToWindow, areaLayout: areaLayoutBinding,
                            followsPlayhead: $followsPlayhead,
                            beatLayers: beatLayerChoices, beatLayerID: beatLayerSelection,
                            clickOnBeats: $clickOnBeats, clickFrequency: $beatClickFrequency,
                            clickVolume: $beatClickVolume, onPreviewClick: { beatClicks.preview() },
                            hasSound: hasSound
                        )
                    }
                    // Into the layout a gesture is changing too, if any, which
                    // is the one drawn: written to the defaults alone, the
                    // bar stayed until the gesture's layout was let go.
                    if !timeline.isOnePicture {
                        Toggle(isOn: Binding(
                            get: { shownAreaLayout.showsLoop },
                            set: { shown in
                                areaLayout.showsLoop = shown
                                liveAreaLayout?.showsLoop = shown
                            }
                        )) {
                            Image(systemName: Design.Symbol.loop)
                        }
                        .help(shownAreaLayout.showsLoop ? "Hide the loop row and turn the loop off" : "Show the loop row and turn the loop on")
                        .accessibilityLabel("Loop row")
                        Toggle(isOn: areaLayoutBinding.showsSections) {
                            Image(systemName: "rectangle.split.3x1")
                        }
                        .help(shownAreaLayout.showsSections ? "Hide the sections row" : "Show the sections row")
                        .accessibilityLabel("Sections row")
                    }
                }
                .buttonStyle(.icon)
                .toggleStyle(.icon)
                Groove(axis: .vertical).frame(height: 16)
                HStack(spacing: 2) {
                    // A pattern has no Sound layers for a take to go on; one
                    // begun on another timeline can still be stopped.
                    if !timeline.isPattern || recorder.isRecording || isSavingTake || showingRecord {
                        Button {
                            showingRecord = true
                        } label: {
                            Image(systemName: recorder.isRecording ? "record.circle.fill" : Design.Symbol.record)
                                .foregroundStyle(recorder.isRecording ? Design.statusDanger : Design.textSecondary)
                        }
                        .help(recorder.isRecording ? "Recording: open to stop" : "Record a take from a microphone or an app onto a new Sound layer")
                        .accessibilityLabel(recorder.isRecording ? "Recording" : "Record")
                        .popover(isPresented: $showingRecord) {
                            RecordPopover(
                                recorder: recorder, isSaving: isSavingTake, onRecord: startRecording, onStop: stopRecording, error: recordError
                            )
                        }
                    }
                    Toggle(isOn: $snapping) {
                        Image(systemName: Design.Symbol.snap)
                    }
                    .help(snapping ? "Snapping on: edges snap to clips, the playhead and beat markers (N)" : "Snapping off (N)")
                    .accessibilityLabel("Snapping")
                    Button {
                        addAdjustmentLayer()
                    } label: {
                        Image(systemName: "slider.horizontal.below.rectangle")
                    }
                    .help("New adjustment layer: effects applied to the layers below it")
                    .accessibilityLabel("New adjustment layer")
                    Button {
                        showingNewShape = true
                    } label: {
                        Image(systemName: "square.on.circle")
                    }
                    .help("New text, shape, waveform or pattern at the playhead, opened in its designer")
                    .accessibilityLabel("New text, shape or pattern")
                    .popover(isPresented: $showingNewShape) {
                        NewShapePopover { kind in
                            showingNewShape = false
                            addShapeLayer(kind)
                        } onChooseSVG: {
                            showingNewShape = false
                            chooseSVG()
                        } onNewPattern: {
                            showingNewShape = false
                            if let patternDesign { return patternDesign.makeNew(like: timelineID) }
                            var made: UUID?
                            host.dispatch(.editProject { made = $0.addNewPattern(like: timelineID) })
                            if let made { host.dispatch(.openTimeline(made, clip: nil)) }
                        }
                    }
                }
                .buttonStyle(.icon)
                .toggleStyle(.icon)
                Groove(axis: .vertical).frame(height: 16)
                HStack(spacing: 2) {
                    Toggle(isOn: $showsEffectsLibrary) {
                        Image(systemName: "square.grid.2x2")
                    }
                    .help(showsEffectsLibrary ? "Hide the Effects Library" : "Show the Effects Library")
                    .accessibilityLabel("Effects Library")
                    if hasSound {
                        Toggle(isOn: $showsMeter) {
                            Image(systemName: "chart.bar.fill")
                        }
                        .help(showsMeter ? "Hide the audio meter" : "Show the audio meter: every track together, left and right")
                        .accessibilityLabel("Audio meter")
                    }
                    Toggle(isOn: $showsSidePanel) {
                        Image(systemName: "sidebar.right")
                    }
                    .help(showsSidePanel ? "Hide the inspector and effects" : "Show the inspector and effects (⇧E for the selected clip's effects)")
                    .accessibilityLabel("Inspector and effects")
                }
                .toggleStyle(.icon)
            }
            .padding(.horizontal, Design.Space.rail)
            .padding(.vertical, Design.Space.close)
            .rail(.raised)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerBarHeight = $0 }

            GeometryReader { geometry in
                TimelineTrackSurface(parent: self, geometry: geometry)
            }
        }
        // Over the pointer while a clip, an edge, a keyframe or a section
        // is dragged.
        .dragTimecodeReadout(frameRate: timeline.frameRate)
        .rubberBandSettling(viewportModel, \.zoomBand)
        .rubberBandSettling(viewportModel, \.scrollBand)
        .rubberBandSettling(viewportModel, \.layerHeightBand)
        // Turned off from the menu, with the pointer still over the tracks.
        .onChange(of: skimming) { _, skimming in
            if !skimming { playback.endSkim() }
        }
        .padding(.top, topPadding)
        .background(KeyPressMonitor(handler: handleKey))
        .background(KeyReleaseMonitor(onRelease: keyReleased))
        .background(FlagsMonitor { TimelinePointers.shared.modifiersChanged(to: $0) })
        .onChange(of: tool) { _, _ in editPoint = nil }
        .background(WindowReader { [hostWindow] in hostWindow.window = $0 })
        // The menus rest while a song is beat matched, or clips
        // are in the motion designer.
        .focusedSceneValueUnlessDrafting(\.timelineActions, actions)
        .background {
            TimelineLoopVisibility(loop: playback.loop, isShown: shownAreaLayout.showsLoop)
        }
        // Anything else selected lets go of the loop region, and so does
        // hiding its bar: Delete mustn't take away a region out of sight.
        .onChange(of: hasOtherThanLoopSelected) { _, picked in
            if picked { isLoopSelected = false }
        }
        .onChange(of: shownAreaLayout.showsLoop) { _, shown in
            if !shown { isLoopSelected = false }
        }
        // Which of their items the menus offer.
        .background {
            TimelineMenuStatePublisher(
                timeline: timeline, selection: menuSelection, playhead: playhead, playback: playback,
                viewportModel: viewportModel, viewport: { currentViewport },
                locked: projectState?.lockedClipIDs ?? [], freezable: freezableClipIDs
            )
        }
        .background {
            DesignMenuPublisher(
                project: project, timelineID: timelineID, clips: menuSelection.clips,
                edge: selection?.timelineID == timelineID ? selection?.transitionEdge : nil, effects: effectsState,
                openTimeline: { host.dispatch(.openTimeline($0, clip: $1)) }
            )
            .focusedSceneValueUnlessDrafting(\.clipActions, clipActions)
        }
        .focusedSceneValueUnlessDrafting(\.timelineEditActions, editActions)
        .messageAlert("The Freeze Frame Wasn’t Added", message: $freezeFrameError)
        .alert("Rename Marker", isPresented: $renamingMarker.isPresent) {
            TextField("Name", text: $markerName)
            Button("Rename", action: commitMarkerName)
            Button("Cancel", role: .cancel) {}
        }
        .environment(autoScroll)
        // Again whenever the timeline changes: the closures read its
        // length, through this view's copy of it.
        .onChange(of: timeline.version, initial: true) { _, _ in
            configureAutoScroll()
            tellScale()
        }
        // Set up again on coming back, and let go of on leaving: its
        // closures hold this view (`TimelineAutoScroll.detach`).
        .onAppear {
            configureAutoScroll()
            tellScale()
            showParkedViewport(of: timelineID)
        }
        .onDisappear {
            autoScroll.detach()
            parkViewport(of: timelineID)
        }
        .onChange(of: TimingKey(timeline), initial: true) { old, new in
            keepZoomThroughRetiming(from: old, to: new)
        }
        // The drags' snapping reads where the playhead is now.
        .onChange(of: ObjectIdentifier(playhead), initial: true) { _, _ in
            snapPlayhead.source = { [playhead] in playhead.time }
        }
        // New objects go on the layer selected here.
        .onChange(of: selectedLayerID, initial: true) { _, id in newObjects?.currentLayerID = id }
        .onChange(of: selection) { _, newValue in
            if editPoint != nil, newValue?.timelineClipID != editPoint?.clipID { editPoint = nil }
            if let newValue {
                if newValue.timelineID == timelineID { selectionAnchor = newValue.timelineClipID }
                selectedLayerID = nil
                pickedSections.clear()
                groupSelection = []
            }
        }
        // Clips and sections gone from the timeline (deleted, moved to
        // another timeline) are no longer picked.
        .onChange(of: timeline.version) { _, _ in
            if !pickedSections.isEmpty { pickedSections.keep(only: Set(timeline.sections.map(\.id))) }
            guard !groupSelection.isEmpty else { return }
            let present = Set(timeline.layers.flatMap(\.clips).map(\.id))
            if !groupSelection.isSubset(of: present) { groupSelection.formIntersection(present) }
        }
        // A song dragged in as the only thing on the timeline: show all of
        // it. Not when deleting the rest leaves a song alone.
        // A song just confirmed in Beat Match: show its beats.
        .onChange(of: beatMatch?.confirmation) { _, confirmation in
            guard let confirmation else { return }
            let layer = timeline.layers.first { layer in
                layer.kind == .music && layer.clips.contains { $0.source == .media(confirmation.assetID) }
            }
            if let layer { beatMarkerChoices.choose(layer.id, for: timelineID) }
        }
        .onChange(of: soleMusic) { old, new in
            if new.clipID != nil, new.clipID != old.clipID, new.clipCount >= old.clipCount { fitToWindow() }
        }
        .onChange(of: beatMarkerKey, initial: true) { _, key in
            let markers = key.layerID.flatMap { timeline.layer(id: $0) }.map { project.beatMarkers(in: $0, tracks: beatTracks) } ?? []
            // The key changes with every edit, which mostly leaves the
            // beats where they were; a new version would redraw the
            // timeline for nothing.
            guard markers != beatMarkers else { return }
            beatMarkers = markers
            beatMarkersVersion &+= 1
        }
        .onChange(of: beatMarkers, initial: true) { _, markers in
            beatClicks.beats = markers.map { BeatClickPlayer.Tick(time: $0.time, isDownbeat: $0.isDownbeat) }
        }
        .onChange(of: clickOnBeats, initial: true) { _, on in beatClicks.isEnabled = on }
        .onChange(of: beatClickFrequency, initial: true) { _, hertz in beatClicks.frequency = hertz }
        .onChange(of: beatClickVolume, initial: true) { _, volume in beatClicks.volume = Float(volume) }
        .onChange(of: timelineID) { oldID, newID in
            // Each timeline comes back zoomed and scrolled as it was left.
            parkViewport(of: oldID)
            showParkedViewport(of: newID)
            expandedJoint = nil
            groupSelection = []
            pickedSections.clear()
            isLoopSelected = false
            highlightedFocus = nil
            editPoint = nil
        }
        // After this update, so a focus that also switched the timeline
        // comes after the reset above.
        .onChange(of: focus, initial: true) { _, _ in
            Task { showFocusedClip() }
        }
    }

    // MARK: - Sections and layers

    func sectionLane(viewport: TimelineViewport, picks: SectionPicks) -> some View {
        let tolerance = snapTolerance(viewport)
        return SectionLane(
            sections: timeline.sections,
            viewport: viewport,
            picks: picks,
            snap: { [liveSnap] time, owner in
                let together = owner.map { sectionPicks.isInGroup($0) } == true ? pickedSections.items.union(groupSelection) : []
                return liveSnap.targets?.nearest(to: time, within: tolerance, excluding: owner, together: together, framed: true)
            },
            resolveMove: { id, start in project.resolvedSectionMove(id, in: timelineID, to: start) },
            resolveEdge: { id, edge, time in project.resolvedSectionEdge(id, edge: edge, in: timelineID, to: time) },
            onSelect: { id in pick([], sections: SelectionSet([id])) },
            onCreate: { start, end in
                var created: UUID?
                host.dispatch(.editProject { created = $0.addSection(in: timelineID, from: start, to: end) })
                return created
            },
            onMove: { id, start in host.dispatch(.editProject { $0.moveSection(id, in: timelineID, to: start) }) },
            resolveCopy: { id, start in project.resolvedSectionCopy(id, in: timelineID, to: start) },
            onCopy: { id, start in
                var copied: UUID?
                host.dispatch(.editProject { copied = $0.copySection(id, in: timelineID, to: start) })
                if let copied { pick([], sections: SelectionSet([copied])) }
            },
            onSetEdge: { id, edge, time in host.dispatch(.editProject { $0.setSectionEdge(id, edge: edge, in: timelineID, to: time) }) },
            onRename: { id, name in host.dispatch(.editProject { $0.renameSection(id, in: timelineID, to: name) }) },
            onDelete: { id in
                if sectionPicks.isInGroup(id) { return deletePicked() }
                host.dispatch(.editProject { $0.deleteSection(id, in: timelineID) })
                if pickedSections.contains(id) { pickedSections.clear() }
            },
            onSnapIndicator: { viewportModel.snapIndicator = $0 },
            onSetColor: { id, color in
                let ids = sectionsActedOn(id)
                host.dispatch(.editProject { $0.setColor(color, ofSections: ids, in: timelineID) })
            },
            onPickColor: { id in pickColor(ofSection: id) },
            onSetFollowsMusic: !timeline.tiesFootageToMusic ? nil : { id, follows in
                let ids = id.map { sectionsActedOn($0) }
                host.dispatch(.editProject { $0.setSectionsFollowMusic(follows, ids, in: timelineID) })
            },
            snapEdge: { [liveSnap] time, id in
                liveSnap.targets?.nearest(to: time, within: tolerance, excluding: id, ownMarkers: true, framed: true)
            },
            group: SectionGroupActions(
                picks: { sectionPicks },
                onClick: { id, click in clickSection(id, click) },
                resolveMove: { delta in
                    host.readProject().groupMoveDelta(
                        groupSelection, sections: pickedSectionIDs, in: timelineID, toward: delta, across: nil
                    ) ?? .zero
                },
                onPreview: { delta in groupMove = delta.map { GroupMovePreview(delta: $0) } },
                onMove: { delta in _ = moveGroup(by: delta) }
            ),
            frameRate: timeline.frameRate,
            markers: markerActions(tolerance: tolerance)
        )
    }

    /// The sections picked, for their lane to draw and drag.
    var sectionPicks: SectionPicks {
        SectionPicks(ids: pickedSections.items, isGroup: pickedSections.count + groupSelection.count > 1, movedBy: groupMove?.delta)
    }

    func drawnBeats(_ viewport: TimelineViewport) -> [CMTime] {
        drawnBeats(pixelsPerSecond: viewport.pixelsPerSecond)
    }

    /// The beat markers drawn, and so snapped to, at a zoom.
    func drawnBeats(pixelsPerSecond: CGFloat) -> [CMTime] {
        BeatMarkerOverlay.drawnMarkers(beatMarkers, pixelsPerSecond: pixelsPerSecond).map(\.time)
    }

    func snapTolerance(_ viewport: TimelineViewport) -> CMTime {
        CMTime(seconds: Double(snapDistance / max(viewport.pixelsPerSecond, 0.0001)), preferredTimescale: 600_000)
    }

    func toggleLinkedAudio(_ layer: TimelineLayer) {
        if audioRevealed.contains(layer.id) { audioRevealed.remove(layer.id) } else { audioRevealed.insert(layer.id) }
    }

    func toggleChannels(_ layer: TimelineLayer) {
        if channelsRevealed.contains(layer.id) { channelsRevealed.remove(layer.id) } else { channelsRevealed.insert(layer.id) }
    }

    /// The disclosure arrow shows the layer's volume row, or hides it.
    func toggleExpanded(_ layer: TimelineLayer) {
        if showsVolume(of: layer) { volumeRevealed.remove(layer.id) } else { volumeRevealed.insert(layer.id) }
    }

    /// Puts an adjustment layer at the top of the stack and selects its clip.
    func addAdjustmentLayer() {
        var created: (layerID: UUID, clipID: UUID)?
        host.dispatch(.editProject { created = $0.addAdjustmentLayer(to: timelineID, from: .zero) })
        // Selection goes by ID; the view hasn't seen the new clip yet.
        if let created {
            host.dispatch(.selectClip(layer: created.layerID, clip: TimelineClip(id: created.clipID, source: .adjustment, startOffset: .zero, trimStart: .zero, trimEnd: .zero)))
        }
    }

    /// Makes a text or a shape at the playhead, where a new object goes
    /// (`EditingProject.addNewObject`), and opens it in its designer.
    func addShapeLayer(_ kind: EffectKind) {
        let start = playheadTime, beside = clipForNewObjects, layer = newObjects?.currentLayerID, least = newObjects?.leastSeconds ?? 0
        var made: EditingProject.NewObject?
        host.dispatch(.editProject {
            made = $0.addNewObject(kind, to: timelineID, from: start, beside: beside, onLayer: layer, leastSeconds: least)
        })
        guard let made else { return }
        design(kind, (made.layerID, made.clipID), at: start)
        newObjects?.show(made)
    }

    /// Opens a clip just made of a generator in the designer for its kind,
    /// which selects it; one with no designer (a Solid) is only selected.
    private func design(_ kind: EffectKind, _ created: (layerID: UUID, clipID: UUID)?, at start: CMTime) {
        guard let created else { return }
        guard let graphs, let designer = EffectDesignerKind.designing(kind) else { return select(created, at: start) }
        // A step of its own, before the designer holds steps back: its
        // Cancel leaves the clip as it was made.
        if let now = history?.current?() { history?.projectDidChange(now) }
        graphs.openEffectDesigner(designer, KeyframeDesignerKey(timelineID: timelineID, clipID: created.clipID))
    }

    private func select(_ made: EditingProject.NewObject?, at start: CMTime) {
        guard let made else { return }
        select((made.layerID, made.clipID), at: start)
        newObjects?.show(made)
    }

    /// Asks for SVG files and puts a clip drawing each at the playhead, as
    /// `addShapeLayer` does (see docs/graphic-layers.md, "SVG"); selects the
    /// last. On the next turn of the run loop, as the browser's Import… is,
    /// so the popover's click is over before the panel runs.
    func chooseSVG() {
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.svg]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            guard panel.runModal() == .OK else { return }
            let urls = panel.urls, start = playheadTime
            Task {
                let (arts, message) = await MediaImportFlow.readVectors(urls)
                if let message { RefusalNotice.shared.tell(message) }
                let beside = clipForNewObjects, layer = newObjects?.currentLayerID, least = newObjects?.leastSeconds ?? 0
                var made: EditingProject.NewObject?
                host.dispatch(.editProject { project in
                    for art in arts { made = project.addNewObject(drawing: art, to: timelineID, from: start, beside: beside, onLayer: layer, leastSeconds: least) ?? made }
                })
                select(made, at: start)
            }
        }
    }

    /// Makes a clip of a generator (text or a shape) at `start` and opens
    /// it in its designer: on `layerID` as a clip moved there would land, or on a
    /// new layer at the top for nil.
    func addGenerator(_ kind: EffectKind, onLayer layerID: UUID?, end: LayerEnd = .top, at start: CMTime) {
        var created: (layerID: UUID, clipID: UUID)?
        activePanel?.current = .timeline
        host.dispatch(.editProject { project in
            created = if let layerID {
                project.addGenerator(kind, to: timelineID, onLayer: layerID, at: start)
            } else {
                // On nothing yet, a pattern's empty layer takes it.
                project.addShapeLayer(
                    kind, to: timelineID, at: end == .bottom && timeline.hasContent ? timeline.layers.count : 0, from: start
                )
            }
        })
        design(kind, created, at: start)
    }

    /// Makes a clip of a generator at `start` on a new layer just above
    /// `layerID`, over the clip it was dropped on, and opens it in its
    /// designer.
    func addGenerator(_ kind: EffectKind, above layerID: UUID, at start: CMTime) {
        let index = timeline.layers.firstIndex(id: layerID) ?? 0
        var created: (layerID: UUID, clipID: UUID)?
        activePanel?.current = .timeline
        host.dispatch(.editProject { created = $0.addShapeLayer(kind, to: timelineID, at: index, from: start) })
        design(kind, created, at: start)
    }

    /// Puts a copy of one of the project's shapes, dragged from the Assets
    /// tab, at `start` on `layerID`, or on a new layer for nil.
    func addShape(_ shape: ShapeDragPayload, onLayer layerID: UUID?, end: LayerEnd = .top, at start: CMTime) {
        var made: (layerID: UUID, clipID: UUID)?
        activePanel?.current = .timeline
        host.dispatch(.editProject {
            made = $0.dropCopy(ofShapes: shape.clipID, in: shape.timelineID, to: timelineID, onLayer: layerID, end: end, at: start)
        })
        select(made, at: start)
    }

    /// Selects a generator's new clip. Selection goes by ID; the view
    /// hasn't seen the new clip yet.
    private func select(_ created: (layerID: UUID, clipID: UUID)?, at start: CMTime) {
        guard let created else { return }
        host.dispatch(.selectClip(layer: created.layerID, clip: TimelineClip(id: created.clipID, source: .graphic, startOffset: start, trimStart: .zero, trimEnd: .zero)))
    }

    func deleteLayer(_ id: UUID) {
        if selectedLayerID == id { selectedLayerID = nil }
        host.dispatch(.deleteLayer(id))
    }

    /// Conform Timeline to Clip: the timeline takes the clip's frame size,
    /// read from its file, its frame rate and its colour space, as one edit.
    func conformTimeline(to clip: TimelineClip) {
        guard case .media(let id) = clip.source, let media = project.mediaClip(id: id) else { return }
        let timelineID = timelineID
        Task { @MainActor in
            let size = await MediaFile.pictureSize(of: media, page: clip.page)
            host.dispatch(.editProject { $0.conformTimeline(timelineID, to: media, frameSize: size) })
        }
    }
}

extension TimelineView: Equatable {
    /// What the timeline draws from (the editor marks it `.equatable()`):
    /// its own timeline as it is, values included, for its lanes and volume
    /// lines; the rest of the project without values or this timeline's
    /// clips (`EditingProject.structure(withoutClipsIn:)`), for the media,
    /// nested timelines and layers' names it shows; the selection, the clip
    /// it is asked to focus on, and the panels it toggles. Not the
    /// playhead, which views of their own follow (`PlayheadState`), so a
    /// tick of it, or an edit of another timeline's values, doesn't redraw
    /// it. Its actions read the project as they act, not as it was drawn.
    ///
    /// The project and its timeline go by their edit stamps (`EditStamp`)
    /// rather than by what they hold; only an edit that left this timeline
    /// as it was is worth taking the rest of the project apart for.
    nonisolated static func == (lhs: TimelineView, rhs: TimelineView) -> Bool {
        MainActor.assumeIsolated {
            lhs.playback === rhs.playback
                && lhs.playhead === rhs.playhead
                && lhs.host === rhs.host
                && lhs.effectsState === rhs.effectsState
                && lhs.timelineID == rhs.timelineID
                && lhs.selection == rhs.selection
                && lhs.focus == rhs.focus
                && lhs.showsEffects == rhs.showsEffects
                && lhs.showsEffectsLibrary == rhs.showsEffectsLibrary
                && lhs.showsSidePanel == rhs.showsSidePanel
                && lhs.showsMeter == rhs.showsMeter
                && lhs.beatTracks.keys == rhs.beatTracks.keys
                && lhs.beatTracks.allSatisfy { rhs.beatTracks[$0.key]?.id == $0.value.id }
                && drawsSameProject(lhs, rhs)
        }
    }

    private static func drawsSameProject(_ lhs: TimelineView, _ rhs: TimelineView) -> Bool {
        let (left, right) = (lhs.project, rhs.project)
        if left.editCount != 0, left.editCount == right.editCount { return true }
        let stamped = lhs.timeline.version != 0 && rhs.timeline.version != 0
        if stamped, lhs.timeline.version != rhs.timeline.version { return false }
        if !stamped, lhs.timeline != rhs.timeline { return false }
        return left.structure(withoutClipsIn: lhs.timelineID) == right.structure(withoutClipsIn: rhs.timelineID)
    }
}
