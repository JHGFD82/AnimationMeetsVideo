import SwiftUI

struct TimelineSelection: Equatable {
    var timelineID: UUID
    var layerID: UUID
    var timelineClipID: UUID
    /// Set when one of the clip's transitions is selected rather than the
    /// clip as a whole.
    var transitionEdge: TransitionEdge? = nil
}

struct EditorView: View {
    @Binding var project: EditingProject
    let history: ProjectHistory
    let analysis: AssetAnalysis
    let replacement: MediaReplacementController
    /// Where the project is saved; nil only while the start sheet is up.
    let packageURL: URL?
    /// In a timeline window, which shares the project window's history
    /// and undo: that window connects the history, not this one.
    let sharesHistory: Bool
    /// Where each timeline was left, which the project's session saves in
    /// its package; nil in a timeline window, whose surface keeps its own.
    let viewMemory: TimelineViewMemory?
    /// Told the timeline being edited whenever another is opened, for a
    /// timeline window's title.
    let onTimelineChange: ((UUID) -> Void)?
    /// Tells this window's edits from the project's other windows'
    /// (`ProjectState.subscript(from:)`), as the project binding given does.
    let windowID: UUID?
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openWindow) private var openWindow
    /// The project's state, shared by its windows, which refuses edits to
    /// clips the motion designer has open (`ProjectState.lock`).
    @Environment(ProjectState.self) private var projectState: ProjectState?
    /// Where scripts read what this window shows; set only in the
    /// project's own window.
    @Environment(\.scriptWindow) private var scriptWindow
    @State private var activeTimelineID: UUID
    @State private var selection: TimelineSelection?
    @State private var playback = PlaybackModel()
    /// The viewer's handles, shared by the surface's viewer and the
    /// external display (see `ViewerCanvasState`).
    @State private var canvasState = ViewerCanvasState()
    @State private var externalDisplay = ExternalDisplayController()
    @State private var renderer = RenderScheduler()
    @State private var beatMatch = BeatMatchController()
    @State private var motionDesign = MotionDesignController()
    @State private var patternDesign = PatternDesignController()
    @State private var tapeScrubber = TapeScrubber()
    /// The floating panel that splits and merges the scenes picked in the
    /// browser.
    @State private var sceneSplitter = SceneSplitter()
    @State private var usesFinder = UsesFinder()
    @State private var exportWindow = ExportWindow()
    /// Asks before a long video with no detected scenes is copied whole.
    @State private var longVideoPrompt = LongVideoCopyPrompt()
    /// The clip last picked in Find All, for the timeline to show.
    @State private var clipFocus: TimelineClipFocus?
    /// A clip skimmed in the browser, which the viewer shows.
    @State private var skim = BrowserSkim()
    /// The browser's previews of this project's timelines. One for every
    /// window's had two projects drop each other's (F38 in
    /// docs/code-review-notes.md).
    @State private var timelinePreviews = TimelinePreviews()
    /// Files on their way into the library, which the browser lists.
    @State private var imports = MediaImports()
    /// Through which clip each timeline is open, for its music.
    @State private var musicUses = MusicUses()
    /// The project as the browser reads and edits it (see `browserProject`).
    @State private var browserAccess = ProjectAccess()
    /// Where this window's moves are shown (docs/interface-motion.md).
    @State private var motionStage = MotionStage()

    /// `selection` is the clip selected to begin with: none in the app,
    /// one for a benchmark hosting the editor with its effects showing.
    /// `playback` is the player to use, for a test to watch; the editor
    /// makes its own otherwise. `timelineID` is the timeline it opens on,
    /// the main one for nil.
    init(
        project: Binding<EditingProject>,
        history: ProjectHistory,
        analysis: AssetAnalysis,
        replacement: MediaReplacementController,
        packageURL: URL?,
        selection: TimelineSelection? = nil,
        playback: PlaybackModel? = nil,
        timelineID: UUID? = nil,
        sharesHistory: Bool = false,
        viewMemory: TimelineViewMemory? = nil,
        onTimelineChange: ((UUID) -> Void)? = nil,
        windowID: UUID? = nil
    ) {
        self.windowID = windowID
        self._project = project
        self.history = history
        self.analysis = analysis
        self.replacement = replacement
        self.packageURL = packageURL
        self.sharesHistory = sharesHistory
        self.viewMemory = viewMemory
        self.onTimelineChange = onTimelineChange
        self._activeTimelineID = State(
            initialValue: timelineID ?? viewMemory?.openTimeline(in: project.wrappedValue) ?? project.wrappedValue.rootTimelineID
        )
        self._selection = State(initialValue: selection)
        if let playback { self._playback = State(initialValue: playback) }
    }

    /// The project for the browser, through an object SwiftUI doesn't
    /// watch, brought up to date at each redraw. Reading `project` itself, or
    /// a `Binding(get:set:)` made for each redraw, which SwiftUI takes as
    /// changed every time, would redraw the browser on every edit however
    /// its `==` compares; this way it redraws only when what it shows
    /// changes. Edits go to the project.
    private var browserProject: ProjectAccess {
        let access = browserAccess
        access.value = project
        let project = $project
        access.write = { project.wrappedValue = $0 }
        return access
    }

    /// The project as it is now, for the callbacks set up once (in
    /// `onAppear` and `connectHistory`) that run long after. The `project`
    /// binding such a callback keeps can read the project from when the
    /// binding was made, not the current one, and an edit through it then
    /// writes that old project back: the motion designer's first edit in
    /// a window opened at launch put back the empty project the window
    /// starts with. The project state always holds the current project;
    /// without one (a test hosting the editor) the binding is all there is.
    private var liveProject: LiveProject {
        if let projectState {
            return LiveProject(read: { projectState.value }, write: { [windowID] in projectState[from: windowID] = $0 })
        }
        let project = $project
        return LiveProject(read: { project.wrappedValue }, write: { project.wrappedValue = $0 })
    }

    var body: some View {
        // No split view: the library sits beside the viewer inside the
        // surface, so the timeline under them spans the whole window.
        VStack(spacing: 0) {
            TimelineEditorSurface(
                stored: $project, timelineID: activeTimeline.wrappedValue,
                selectTimeline: { [activeTimeline] in activeTimeline.wrappedValue = $0 }, selection: $selection,
                playback: playback, analysis: analysis, offlineMedia: replacement.missingMedia,
                clipFocus: clipFocus,
                projectName: project.name,
                projectSize: packageURL.map(ProjectSizeLabel.init(packageURL:)),
                headerActions: AnyView(EditorToolbar(
                    project: $project,
                    activeTimelineID: activeTimeline,
                    selection: $selection,
                    playback: playback,
                    canvasState: canvasState,
                    externalDisplay: externalDisplay,
                    analysis: analysis,
                    renderer: renderer,
                    exportWindow: exportWindow,
                    musicUses: musicUses
                )),
                canvasState: canvasState,
                musicUses: musicUses
            ) {
                BrowserPanel(
                    access: browserProject, activeTimelineID: activeTimeline.wrappedValue, selection: $selection,
                    analysis: analysis, replacement: replacement, packageURL: packageURL,
                    onOpenTimeline: openTimeline,
                    onOpenTimelineInNewWindow: packageURL.map { url in
                        { [openWindow] id in openWindow(id: TimelineWindow.groupID, value: TimelineWindowRef(projectURL: url, timelineID: id)) }
                    },
                    shown: BrowserPanel.Shown(structure: project.structure, activeTimelineID: activeTimelineID, selection: selection)
                )
                .equatable()
                .grooved(.trailing)
                // What the scene splitter's popover points at.
                .windowPopoverSource(.sceneSplitter)
            }
            .environment(renderer)
            .environment(skim)
            .environment(timelinePreviews)
            .environment(imports)
            .environment(sceneSplitter)
            .environment(usesFinder)
            .environment(\.timelineViewMemory, viewMemory)
            // Under the designers' cards, which come next.
            .motionStage(motionStage)
        }
        // While a song is beat matched, or clips are in the motion
        // designer, its card stands along the bottom of the window and the
        // rest of the editor takes no clicks and is dimmed, but for the
        // picture, unless that is on the external display too; a click on it
        // gives the card the keyboard. It stays readable, and the timeline
        // can still be scrolled and zoomed to look along it
        // (`WindowInputBlock.lookingEvents`). Drawn in this window, not one
        // of its own, so a screen share of the window shows it.
        .disabled(beatMatch.isActive || motionDesign.isActive)
        // Outside the renderer's environment above, so it is handed on here,
        // for the clips' render bars.
        .overlay { DraftCardStage(card: beatMatch.card ?? motionDesign.card, viewer: canvasState).environment(renderer) }
        // The scene splitter and the Python Console, drawn in this window
        // beside what they point at.
        .overlayPreferenceValue(WindowPopoverAnchors.self) { anchors in
            EditorPopovers(anchors: anchors, splitter: sceneSplitter)
        }
        // Why something just asked for wasn't done, under the header.
        .overlay(alignment: .top) {
            RefusalNoticeView(notice: .shared)
                .padding(.top, 52)
                .padding(.horizontal, Design.Space.sheet)
        }
        // The pointer is kept out meanwhile (`WindowInputBlock`); a skim
        // under way when the card opened stops with it.
        .onChange(of: beatMatch.isActive || motionDesign.isActive) { _, blocked in
            guard blocked else { return }
            skim.end()
            playback.endSkim()
        }
        // So does one under way when a dialog opens over a window, which
        // then keeps the pointer out too (`WindowInputBlock`).
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { _ in
            skim.end()
            playback.endSkim()
        }
        .environment(beatMatch)
        .environment(motionDesign)
        .environment(patternDesign)
        .environment(\.editorWindowID, windowID)
        .background(Design.Surface.base.color)
        // A picture can only be judged against a neutral dim surround, so
        // the editor is dark whatever the system appearance is. See
        // `DesignSystem`.
        .preferredColorScheme(.dark)
        .tint(Design.accent)
        .environment(\.projectHistory, history)
        .environment(tapeScrubber)
        // The tape scrubber plays only the Main timeline.
        .onChange(of: activeTimeline.wrappedValue == project.rootTimelineID, initial: true) { _, isMain in
            tapeScrubber.isMainTimeline = isMain
        }
        // A timeline opened is shown at its playhead, not under a skim of
        // the browser.
        .onChange(of: activeTimeline.wrappedValue, initial: true) { _, id in
            scriptWindow?.timelineID = id
        }
        .onChange(of: selection, initial: true) { _, picked in
            scriptWindow?.selection = picked
        }
        .onChange(of: activeTimeline.wrappedValue) { _, id in
            onTimelineChange?(id)
            skim.end()
            // Once the surface has kept where the timeline before was left.
            Task { viewMemory?.save(for: project) }
        }
        .onDisappear {
            // A color picker left open mustn't go on recoloring a project
            // no longer on screen.
            BarColorPanel.shared.end()
            // Its changes are in the project, so they are kept, as the
            // Keyframe Designer's are.
            patternDesign.done()
            sceneSplitter.close()
            usesFinder.close()
            // An export of a project whose window is gone stops with it,
            // which closing it asked about (`ExportWindow.confirmStopping`).
            exportWindow.cancel()
            exportWindow.close()
            // Background renders and viewer copies stop with it: the
            // renderer's worker held it while it ran, so every stretch
            // pending was rendered into the package after its window had
            // gone and its lock been let go (code-review-notes.md, F132).
            renderer.packageURL = nil
        }
        .onChange(of: project.id) { _, _ in
            // The timeline open when the project was last left, if any.
            activeTimelineID = viewMemory?.openTimeline(in: project) ?? project.rootTimelineID
            selection = nil
            skim.end()
            sceneSplitter.close()
            usesFinder.close()
            exportWindow.close()
            longVideoPrompt.reset()
            beatMatch.discardAndClose()
            motionDesign.discardAndClose()
            patternDesign.abandon()
        }
        .onChange(of: project) { oldValue, newValue in projectDidChange(newValue, from: oldValue) }
        .onReceive(NotificationCenter.default.publisher(for: .spectrogramsChanged)) { _ in analysisArrived() }
        .runsExpressions(of: project, projectState: projectState) { expressionResultsArrived() }
        .background {
            AnalysisFollower(
                analysis: analysis,
                onBeats: { beats in
                    if DetectedBeats.shared.update(beats, owner: ObjectIdentifier(analysis)) { analysisArrived() }
                },
                // Scenes found for a clip already placed: copy its scene,
                // not the whole file.
                onScenes: {
                    let project = liveProject.read()
                    renderer.viewerCopies.update(project: project)
                    renderer.subjectMasks.update(project: project)
                }
            )
        }
        .onChange(of: AssetAnalysis.inputs(of: project)) { _, _ in analysis.update(with: project) }
        .onChange(of: packageURL, initial: true) { _, url in
            renderer.packageURL = url
            exportWindow.packageURL = url
        }
        // Closing it, or its project, asks before stopping an export.
        .background(WindowReader { [exportWindow, longVideoPrompt] in
            exportWindow.editorWindow = $0
            longVideoPrompt.window = $0
        })
        // A long video in a timeline with no detected scenes, whose copy
        // waits for an answer: as the project opens, and when one is
        // placed later.
        .onChange(of: longVideoQuestions, initial: true) { _, videos in
            longVideoPrompt.ask(about: videos) { choice, videos in answerLongVideos(choice, videos) }
        }
        .onChange(of: playback.memoryScale < 1) { _, isSmaller in
            if isSmaller {
                RefusalNotice.shared.tell("This timeline\u{2019}s frames need more memory than this Mac can spare, so the viewer draws them smaller. A smaller frame size, or fewer layers or effects at once, would let it draw them in full.")
            }
        }
        .onChange(of: renderer.isShortOfSpace) { _, isShort in
            if isShort {
                RefusalNotice.shared.tell("The disk the project is on is almost full, so its clips and effects aren\u{2019}t being prepared for smooth playback. Free some space to let that go on.")
            }
        }
        .onAppear {
            scriptWindow?.playhead = { [playback] in playback.currentTime }
            let live = liveProject
            beatMatch.onEdit = live.edit
            beatMatch.onOpen = { [playback] in playback.player.pause() }
            motionDesign.onEdit = live.edit
            motionDesign.projectState = projectState
            // An edit refused, from this window or another: because it
            // would change a clip the motion designer has open, or, by
            // hand, keyframes a Keyframe Designer method made, which are
            // baked first.
            projectState?.onRefused = { refusal in
                switch refusal {
                case .lockedClip:
                    ClipLockRefusal.signal()
                case .lockedTimeline, .keptItem:
                    RefusalNotice.shared.tell(TimelineLockRefusal.message(refusal, in: live.read()))
                case .drivenKeyframes(let edit):
                    DrivenKeyframesWarning.show(edit) {
                        live.edit { $0.bakeKeyframing(edit.effectID, ofClip: edit.clipID, in: edit.timelineID) }
                    }
                }
            }
            motionDesign.history = history
            beatMatch.history = history
            patternDesign.connect(PatternDesignController.Editor(
                project: live, projectState: projectState, windowID: windowID, history: history,
                shownTimeline: { [activeTimeline] in activeTimeline.wrappedValue },
                show: { [$activeTimelineID] in $activeTimelineID.wrappedValue = $0 },
                stopPlaying: { [playback] in playback.player.pause() },
                copies: { [copies = renderer.viewerCopies] in copies.index }
            ))
            // Renders neither this step nor the one before uses are deleted.
            renderer.history = history
            motionDesign.playback = playback
            motionDesign.onOpen = { [playback] in playback.player.pause() }
            motionDesign.sceneTracks = { [analysis] in analysis.tracks }
            sceneSplitter.sceneTracks = { [analysis] in analysis.tracks }
            // The ProRes copies cover whole scenes, found from the scores.
            renderer.viewerCopies.sceneTracks = { [analysis] in analysis.tracks }
            // Subject mattes are made a scene at a time.
            renderer.subjectMasks.sceneTracks = { [analysis] in analysis.tracks }
            sceneSplitter.onEdit = live.edit
            sceneSplitter.onFreezeFrame = { [renderer] media, time in
                FreezeFrames.add(packageURL: renderer.packageURL, edit: live.edit) { packageURL in
                    try await FreezeFrameCapture.capture(media, at: time, packageURL: packageURL)
                } adding: { project, still in
                    project.addFreezeFrame(still, from: FrozenFrame(assetID: media.id, time: time))
                } failed: {
                    RefusalNotice.shared.tell($0)
                }
            }
            sceneSplitter.update(project: project)
            // A use picked in Find All opens its timeline on its clip,
            // zoomed to fit it, centered and lit up.
            usesFinder.onShow = { use in
                guard patternDesign.allowsShowing(use.timelineID) else { return }
                activeTimelineID = use.timelineID
                selection = TimelineSelection(timelineID: use.timelineID, layerID: use.layerID, timelineClipID: use.clipID)
                clipFocus = TimelineClipFocus(timelineID: use.timelineID, layerID: use.layerID, clipID: use.clipID)
            }
            usesFinder.update(project: project)
            connectHistory()
            analysis.projectSource = live.read
            analysis.update(with: project)
        }
        .onChange(of: undoManager) { _, _ in connectHistory() }
        // A file that comes back can be analyzed again.
        .onChange(of: replacement.missingMedia) { _, _ in analysis.retryUnavailable(in: project) }
    }

    /// The long videos whose copies wait for an answer that the person
    /// is to be asked about (`LongVideoCopyPrompt.videos`).
    private var longVideoQuestions: [LongVideoCopyPrompt.Video] {
        LongVideoCopyPrompt.videos(awaiting: renderer.viewerCopies.awaitingAgreement, in: project) {
            analysis.failure(.scenes, for: $0) != nil
        }
    }

    /// Carries out the answer about long videos: detection is turned on
    /// (an undoable edit) or tried again, so only the scenes used are
    /// copied; or the whole copies are let go ahead.
    private func answerLongVideos(_ choice: LongVideoCopyPrompt.Choice, _ videos: [LongVideoCopyPrompt.Video]) {
        switch choice {
        case .detectScenes:
            let off = videos.filter(\.detectionIsOff).map(\.id)
            let live = liveProject
            if !off.isEmpty {
                live.edit { project in
                    for id in off { project.setDetectsScenes(true, ofAsset: id) }
                }
            }
            for video in videos where !video.detectionIsOff {
                analysis.retry(.scenes, for: video.id, in: live.read())
            }
        case .copyWhole:
            renderer.viewerCopies.allowWholeCopies(of: videos.map(\.id))
        case .notNow:
            break
        }
    }

    /// Records an edit for undo and brings the view state along. Clips
    /// follow the songs they are attached to, and keyframing effects whose
    /// clip or beats moved make their keyframes again, first, so they join
    /// this edit's undo step: this runs again with the result, which
    /// records it. Undo and redo put back the baseline, which is already
    /// as it should be, so nothing follows then.
    private func projectDidChange(_ newValue: EditingProject, from oldValue: EditingProject) {
        var refreshed = newValue
        // Music put on another timeline outside its editor, as by a
        // script, is the project's too.
        if newValue != history.baseline, refreshed.gatherMusic() {
            project = refreshed
            return
        }
        if newValue != history.baseline, refreshed.followMusic(from: oldValue) {
            // Refused, with a beep, when it would move a clip the motion
            // designer has open: the clips stay where they are, and the
            // edit that moved the song goes on to be recorded.
            let follows = projectState?.allows(refreshed, from: windowID) ?? true
            project = refreshed
            if follows {
                tellIfSongSettledBack(in: refreshed, from: newValue)
                return
            }
        }
        refreshed = newValue
        // A transition at a cut never plays past its clips' own scenes,
        // whatever the edit (a retime, a clip moved up to another); undo
        // and redo put back what was.
        let refitted = newValue != history.baseline && newValue.id == oldValue.id
            && refreshed.keepTransitionsWithinScenes(after: oldValue, sceneTracks: analysis.tracks)
        if refreshed.refreshKeyframing(after: oldValue) || refitted {
            // Follows from the edit, so a locked clip takes it too.
            writeDerived { project = refreshed }
            return
        }
        if newValue != history.baseline, newValue.id == oldValue.id, let note = newValue.colorSpaceNote(after: oldValue) {
            RefusalNotice.shared.tell(note)
        }
        history.projectDidChange(newValue)
        keepViewStateValid(for: newValue)
        beatMatch.update(project: newValue)
        // With the music it opened with; it covers the open timeline.
        patternDesign.update(project: newValue)
        motionDesign.update(project: newValue[musicIn: musicUses.view(of: activeTimelineID)])
        sceneSplitter.update(project: newValue)
        usesFinder.update(project: newValue)
    }

    /// Says why a song moved in a nested timeline is back where it was
    /// there: the clip playing that timeline followed the song in Main.
    private func tellIfSongSettledBack(in followed: EditingProject, from edited: EditingProject) {
        let view = musicUses.view(of: activeTimelineID)
        guard let before = edited.musicPlacement(in: view), let after = followed.musicPlacement(in: view),
              before.role == .contained, before.offset != after.offset
        else { return }
        RefusalNotice.shared.tell("This timeline moved with the song in Main, so it plays over the same part. Turn off Follow Music on its clip to move the song alone.")
    }

    /// Keyframing effects waiting on analysis make their keyframes: Audio
    /// Keys when a file's spectrogram arrives, Beat Keys when its detected
    /// beats do. That is the analysis arriving, not an edit, so it is made
    /// in the undo baseline too rather than recorded.
    private func analysisArrived() {
        // Expressions waiting on a sound or beats run now they are here.
        ExpressionRunner.shared.runWaiting(in: project)
        var refreshed = project
        guard refreshed.refreshKeyframing() else { return }
        history.adopt { $0.refreshKeyframing() }
        writeDerived { project = refreshed }
    }

    /// Expressions whose runs have finished make their keyframes. As with
    /// analysis, applying the code was the edit; the result arriving isn't
    /// one, so it is made in the undo baseline too.
    private func expressionResultsArrived() {
        // A run made from a drag still held goes into the drag, for the
        // viewer to follow; the drag's end commits it.
        projectState?.applyExpressionResultsWhileHeld()
        var refreshed = project
        guard refreshed.applyExpressionResults() else { return }
        history.adopt { $0.applyExpressionResults() }
        writeDerived { project = refreshed }
    }

    /// Writes what follows from an edit or from analysis arriving, which
    /// clips locked by the motion designer take too.
    private func writeDerived(_ write: () -> Void) {
        if let projectState { projectState.writeDerived(write) } else { write() }
    }

    /// The timeline being edited, read against the current project: the
    /// stored ID until it names a timeline this project has, else the
    /// root. The stored ID catches up in `onChange(of: project.id)`, one
    /// update after a new project arrives. Showing the stale one for that
    /// update made the library list the root timeline and then remove it
    /// straight away, while it was still measuring the rows it had just
    /// inserted, which AppKit warns is a reentrant table update.
    private var activeTimeline: Binding<UUID> {
        Binding(
            get: { project.timeline(id: activeTimelineID) != nil ? activeTimelineID : project.rootTimelineID },
            set: { if patternDesign.allowsShowing($0) { activeTimelineID = $0 } }
        )
    }

    /// Opens a timeline picked in the browser, a pattern in its designer.
    private func openTimeline(_ id: UUID) {
        if project.timeline(id: id)?.isPattern == true { patternDesign.open(id) } else { activeTimeline.wrappedValue = id }
    }

    private func connectHistory() {
        guard !sharesHistory else { return }
        history.undoManager = undoManager
        let live = liveProject
        // Undo and redo put back what was made before, so a step that
        // changes a driven control's keyframes isn't an edit by hand.
        history.restore = { [projectState] snapshot in
            if let projectState {
                projectState.writeRestored { live.write(snapshot) }
            } else {
                live.write(snapshot)
            }
        }
        history.current = live.read
        history.willSettle = { [projectState] in projectState?.letGo() }
        // Undo and redo can't take back clips the motion designer has open.
        history.canRestore = { [projectState] in projectState?.allows($0) ?? true }
        history.onRefused = ClipLockRefusal.signal
        // Undo names say which scene of a video a clip plays.
        history.scenes = { [analysis] project, assetID in
            analysis.tracks[assetID].map { project.scenes(ofAsset: assetID, track: $0) }
        }
    }

    /// Undo and redo can remove the timeline or clip the view was pointing at.
    private func keepViewStateValid(for project: EditingProject) {
        if project.timeline(id: activeTimelineID) == nil {
            activeTimelineID = project.rootTimelineID
        }
        if let selection, project.timelineClip(of: selection) == nil {
            self.selection = nil
        }
    }
}

extension EditorView: Equatable {
    /// Whether the editor was made from the same things: the app's history,
    /// analysis and replacement (the same objects) and package. The project
    /// binding is left out: it reaches the same state each time, and the
    /// editor follows the project through it. Without this, the app's scene,
    /// which SwiftUI runs again whenever any of the app's state changes,
    /// rebuilt the whole editor at every edit (the app marks it
    /// `.equatable()`).
    nonisolated static func == (lhs: EditorView, rhs: EditorView) -> Bool {
        MainActor.assumeIsolated {
            lhs.history === rhs.history && lhs.analysis === rhs.analysis && lhs.viewMemory === rhs.viewMemory
                && lhs.replacement === rhs.replacement && lhs.packageURL == rhs.packageURL
        }
    }
}

/// Reads and edits a project where it is kept, rather than through a
/// binding's copy of it (see `EditorView.liveProject`).
@MainActor
struct LiveProject {
    let read: @MainActor @Sendable () -> EditingProject
    let write: @MainActor @Sendable (EditingProject) -> Void

    /// Applies an edit to the project as it is now.
    func edit(_ change: (inout EditingProject) -> Void) {
        var project = read()
        change(&project)
        write(project)
    }
}

/// A project kept where SwiftUI doesn't watch it, with the way to edit it,
/// for a view that redraws on comparing what it shows rather than on every
/// edit (see `EditorView.browserProject`).
@MainActor
final class ProjectAccess {
    /// The project as of the owner's last redraw, or the last edit made
    /// through this.
    var value = EditingProject.empty
    /// Puts an edited project in place of the owner's.
    var write: (EditingProject) -> Void = { _ in }

    /// Reads and edits the project, for views below that take a binding.
    var binding: Binding<EditingProject> {
        Binding(get: { self.value }, set: { newValue in
            self.value = newValue
            self.write(newValue)
        })
    }
}
