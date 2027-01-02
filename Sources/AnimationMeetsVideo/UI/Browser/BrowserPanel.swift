import AppKit
import CoreMedia
import SwiftUI
import UniformTypeIdentifiers

/// What the browser lists.
enum BrowserTab: String, CaseIterable, Identifiable {
    case clips, timelines, generators

    var id: Self { self }

    var title: String {
        switch self {
        case .clips: "Assets"
        case .timelines: "Timelines"
        case .generators: "Generators"
        }
    }

    /// Shown for it in a browser too narrow for tabs, which has a menu.
    var symbol: String {
        switch self {
        case .clips: "tray.full"
        case .timelines: "rectangle.stack"
        case .generators: "square.on.circle"
        }
    }

    /// The tabs of a window, which while it designs a pattern has only the
    /// one whose contents can go in it.
    static func offered(designingPattern: Bool) -> [BrowserTab] {
        designingPattern ? [.clips] : allCases
    }
}

/// The browser left of the viewer: what can go into a timeline, in tabs.
/// See docs/browser.md.
struct BrowserPanel: View {
    /// The project, read and edited through an object SwiftUI doesn't
    /// watch, so only `==` decides when the browser redraws.
    let access: ProjectAccess
    let activeTimelineID: UUID
    @Binding var selection: TimelineSelection?
    let analysis: AssetAnalysis
    let replacement: MediaReplacementController
    let packageURL: URL?
    /// Opens a timeline in the editor, from the Timelines tab (not compared
    /// in `==`; it always sets the editor's active timeline).
    var onOpenTimeline: (UUID) -> Void = { _ in }
    /// Opens a timeline in a window of its own; nil where there is none.
    var onOpenTimelineInNewWindow: ((UUID) -> Void)?
    /// What the browser shows, as the editor had it when it drew, which the
    /// comparison uses (see `==`): the bindings always read the current
    /// values.
    let shown: Shown

    private var project: EditingProject {
        get { access.value }
        nonmutating set { access.binding.wrappedValue = newValue }
    }

    struct Shown: Equatable {
        /// The project without its values (`EditingProject.structure`):
        /// the media, the timelines and what of the media they use.
        var structure: EditingProject
        var activeTimelineID: UUID
        var selection: TimelineSelection?
    }
    @State private var importError: String?
    @Environment(MediaImports.self) private var imports: MediaImports?
    /// The editor's playhead, where a double-clicked generator starts.
    @Environment(PlayheadState.self) private var playhead: PlayheadState?
    @State private var showingSettings = false
    /// A shape to open in its designer once its timeline is shown.
    @State private var awaitingDesign: PlacedShape?
    /// Footage from Show in Assets, for the Assets tab to pick.
    @State private var revealing: MediaPiece?
    /// Footage asked for that the project doesn't have: it is about to, or
    /// it is another window's.
    @State private var awaitedPiece: MediaPiece?
    /// A pattern just finished, for the Assets tab to pick.
    @State private var revealingPattern: UUID?
    /// What the Assets tab's filter bar lets through, kept while the window
    /// is open, across switching tabs.
    @State private var keywordFilter = KeywordFilter()
    /// A tab no longer offered (Presets moved to the Effects Library)
    /// doesn't read as a `BrowserTab`, so it opens on Clips.
    @AppStorage(Preferences.browserTab) private var tab = BrowserTab.clips
    @AppStorage(Preferences.browserSort) private var sort = BrowserSort.added
    @AppStorage(Preferences.timelinesLayout) private var timelinesLayout = TimelinesLayout.filmstrips
    @AppStorage(Preferences.thumbnailInterval) private var interval = ThumbnailInterval.all
    @AppStorage(Preferences.thumbnailSize) private var thumbnailSize = ThumbnailSize.medium
    @AppStorage(Preferences.browserSkimming) private var skimming = true
    @AppStorage(Preferences.browserSkimAudio) private var skimAudio = true
    @AppStorage(Preferences.browserMutesAddedSound) private var mutesAddedSound = false

    /// Turns the browser to the tab picked.
    @State private var turn = PanelTurn()
    /// Where moves of the browser, and from it, are shown.
    @Environment(\.motionStage) private var motionStage
    @Environment(PatternDesignController.self) private var patternDesign: PatternDesignController?
    /// The designers of the timeline beside the browser.
    @Environment(KeyframeGraphHUDs.self) private var graphs: KeyframeGraphHUDs?
    @Environment(\.projectHistory) private var history
    @Environment(TimelineNaming.self) private var naming: TimelineNaming?
    @Environment(NewObjects.self) private var newObjects: NewObjects?
    /// The clip a new object goes beside: the one selected in the timeline.
    private var clipForNewObjects: UUID? { selection.flatMap { $0.timelineID == activeTimelineID ? $0.timelineClipID : nil } }

    private var isDesigningPattern: Bool { patternDesign?.isActive == true }
    private var designedPattern: UUID? { isDesigningPattern ? activeTimelineID : nil }
    private var offeredTabs: [BrowserTab] { BrowserTab.offered(designingPattern: isDesigningPattern) }
    /// The tab chosen, or while it isn't offered the first that is; it is
    /// back when the Pattern Designer closes.
    private var shownTab: BrowserTab { offeredTabs.contains(tab) ? tab : offeredTabs[0] }

    private var tabSelection: Binding<BrowserTab> {
        let shown = shownTab, tabs = offeredTabs
        return Binding(get: { shown }, set: { picked in
            turn.go(from: shownTab, to: picked, among: tabs, on: motionStage) { tab = picked }
        })
    }

    /// What a double-click on a shape does; nothing while a pattern is
    /// designed.
    private var shapeDesign: ((PlacedShape) -> Void)? {
        guard !isDesigningPattern else { return nil }
        return { shape in design(shape) }
    }

    /// Whether the Shape Designer is open, which has the browser for its
    /// shapes meanwhile.
    private var designsShapes: Bool { graphs?.effectDesign?.kind == .shape }

    /// Whether there are shapes, text or patterns, which the Assets tab
    /// lists.
    private var hasObjects: Bool {
        project.timelines.contains { $0.isPattern && $0.id != designedPattern } || project.timelines.contains { $0.layers.contains { $0.clips.contains { $0.source == .graphic } } }
    }

    var body: some View {
        ZStack {
            // Kept for its place in the list and what is picked, but out of
            // sight to the side and not just hidden: its monitors would
            // hear the clicks and keys the card leaves this part of the
            // window (`WindowInputBlock.isLive`).
            tabs
                .offset(x: designsShapes ? -10_000 : 0)
                .disabled(designsShapes)
                .accessibilityHidden(designsShapes)
            if designsShapes, let graphs {
                DesignerAssets(hud: graphs, onAdd: { newObjects?.addToDesign?($0) }, onDeselect: { newObjects?.deselectInDesign?() })
            }
        }
        .clipped()
        .panelSurface(.base)
        .onReceive(NotificationCenter.default.publisher(for: .revealInBrowser)) { note in
            guard let piece = note.object as? MediaPiece else { return }
            reveal(piece)
        }
        // A freeze frame just made, once the browser has it.
        .onChange(of: shown.structure.clips.count) { _, _ in
            if let awaited = awaitedPiece { reveal(awaited) }
        }
        // The list, once it shows, takes it from there. A pattern's designer
        // has no Timelines tab, and what is put in one there keeps its name.
        .onChange(of: naming?.toName) { _, made in
            guard made != nil else { return }
            if offeredTabs.contains(.timelines) { tab = .timelines } else { naming?.toName = nil }
        }
        // Without this a new pattern was nowhere to be seen once finished.
        .onChange(of: patternDesign?.toReveal, initial: true) { _, finished in
            guard let finished else { return }
            patternDesign?.toReveal = nil
            guard project.timeline(id: finished) != nil else { return }
            tab = .clips
            revealingPattern = finished
        }
        // Files from the Finder. The app's own drags are URLs too, but
        // never file URLs.
        .dropDestination(for: URL.self) { (urls, _) -> Bool in !designsShapes && importDropped(urls) }
        .messageAlert("Import Failed", message: $importError)
        .onChange(of: activeTimelineID) { _, shown in
            if let shape = awaitingDesign, shape.timelineID == shown { openDesigner(of: shape) }
            awaitingDesign = nil
        }
        .focusedSceneValue(\.importMedia, FileMenuAction(subject: menuSubject, run: importMedia))
        .focusedSceneValue(\.newPattern, isDesigningPattern ? nil : FileMenuAction(subject: menuSubject, run: makePattern))
    }

    /// Shows `piece` in the Assets tab, or once it is in the project.
    private func reveal(_ piece: MediaPiece) {
        let isHere = project.mediaClip(id: piece.assetID) != nil
        awaitedPiece = isHere ? nil : piece
        guard isHere else { return }
        tab = .clips
        revealing = piece
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            PanelTabBar(tabs: offeredTabs, selection: tabSelection, title: \.title, symbol: \.symbol) {
                Button {
                    showingSettings.toggle()
                } label: {
                    Image(systemName: Design.Symbol.viewOptions)
                }
                .buttonStyle(.icon)
                .help("View options")
                .accessibilityLabel("View options")
                .popover(isPresented: $showingSettings, arrowEdge: .bottom) { settings }
                Button(action: importMedia) {
                    Image(systemName: Design.Symbol.add)
                }
                .buttonStyle(.icon)
                .help("Import media")
                .accessibilityLabel("Import media")
            }
            // Made again as the Shape Designer gives the browser back: laid
            // out while it was out of sight, the tabs came back tiny.
            .id(designsShapes)
            .tabBar(of: turn)
            switch shownTab {
            case .clips:
                if project.clips.isEmpty && imports?.items.isEmpty != false && !hasObjects {
                    noMedia
                } else {
                    MediaProblemsBar(
                        controller: replacement,
                        context: .init(project: access.binding, analysis: analysis, packageURL: packageURL)
                    )
                    ClipsTab(
                        access: access, activeTimelineID: activeTimelineID, selection: $selection,
                        analysis: analysis, replacement: replacement, packageURL: packageURL,
                        revealing: $revealing, onImport: importMedia, onAddShape: addCopy,
                        onDesignShape: shapeDesign,
                        onEmbedPattern: embedPattern, onOpenPattern: onOpenTimeline,
                        onOpenPatternInNewWindow: onOpenTimelineInNewWindow,
                        designedPattern: designedPattern, revealingPattern: $revealingPattern, keywordFilter: $keywordFilter
                    )
                }
            case .timelines: timelinesList
            case .generators: generatorsList
            }
        }
        .turned(by: turn)
    }

    /// What the menus' Import and New Pattern work on: the timeline shown,
    /// and where the project is kept, which files are copied into.
    private var menuSubject: AnyHashable { [activeTimelineID, packageURL] as [AnyHashable?] }

    /// The Assets tab of a project with no media yet: where everything
    /// starts, so it says how to begin rather than showing nothing. Files
    /// dropped on it land as on the list.
    private var noMedia: some View {
        ContentUnavailableView {
            Label("No media yet", systemImage: "film.stack")
        } description: {
            Text("Import footage and music, or drag files here from the Finder.")
        } actions: {
            Button("Import Media…", action: importMedia)
                .help("Choose video, pictures, music or PDFs to add to the project")
                .buttonStyle(.borderedProminent)
                .tint(Design.accentFill)
        }
        .frame(maxHeight: .infinity)
        // A double-click anywhere on it imports too, as on the list.
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: importMedia)
    }

    /// The order, time per thumbnail and thumbnail size, for every browser tab.
    private var settings: some View {
        PopoverFrame(spacing: Design.Space.group) {
            Picker("Sort by", selection: $sort) {
                ForEach(BrowserSort.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.menu)
            .help("The order of the clips, and of the timelines when sorted by name")
            // Only timelines nest, so only their tab offers the tree.
            if shownTab == .timelines {
                Picker("Timelines", selection: $timelinesLayout) {
                    ForEach(TimelinesLayout.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
                .pickerStyle(.segmented)
                .help("Show the Timelines tab as filmstrips to skim, or as the tree of what embeds what, with names, durations and settings")
            }
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                HStack {
                    Text("Time per thumbnail")
                    Spacer()
                    Text(interval.title)
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textSecondary)
                }
                // The most thumbnails on the left, one per clip on the right.
                let last = Double(ThumbnailInterval.allCases.count - 1)
                Slider(
                    value: Binding(
                        get: { last - Double(interval.rawValue) },
                        set: { interval = ThumbnailInterval(rawValue: Int((last - $0).rounded())) ?? .all }
                    ),
                    in: 0...last,
                    step: 1
                ) {
                    Text("Time per thumbnail")
                } minimumValueLabel: {
                    Text("1 s")
                } maximumValueLabel: {
                    Text("All")
                }
                .labelsHidden()
                .help("How much of a clip each thumbnail stands for: fewer seconds show more of it and take longer to draw")
                .accessibilityValue(interval.title)
            }
            Picker("Thumbnail size", selection: $thumbnailSize) {
                ForEach(ThumbnailSize.allCases) { size in
                    Text(size.title).tag(size)
                }
            }
            .pickerStyle(.segmented)
            .help("How large the browser draws its thumbnails")
            VStack(alignment: .leading, spacing: Design.Space.tight) {
                Toggle("Skimming", isOn: $skimming)
                    .help("Show the frame under the pointer in the viewer as it moves over a clip; off, click to show a frame")
                // Sound comes with skimming, so it is set under it.
                Toggle("Skim audio", isOn: $skimAudio)
                    .help("Play a moment of a clip's sound at each frame skimmed to")
                    .disabled(!skimming)
                    .padding(.leading, Design.Space.step)
            }
            Toggle("Mute added video sound", isOn: $mutesAddedSound)
                .help("Put video on the timeline with its sound muted; detaching the sound unmutes it")
        }
        .font(Design.Typeface.label)
    }

    private var timelinesList: some View {
        TimelinesList(
            project: project, activeTimelineID: activeTimelineID,
            onOpen: onOpenTimeline,
            onEmbed: embed,
            onEmbedInto: { dropped, timelineID in embed(dropped.pieces, into: timelineID, takingFromBin: dropped.binClipIDs) },
            onDuplicate: { id in project.duplicateTimeline(id) },
            onRename: { id, name in project.renameTimeline(id, to: name) },
            onOpenInNewWindow: onOpenTimelineInNewWindow,
            onDelete: { ids in project.deleteTimelines(ids) }
        )
    }

    private var generatorsList: some View {
        let selected = selection.flatMap { selection in
            project.clipAndLayer(selection.timelineClipID, in: selection.timelineID)?.clip.source == .graphic ? selection : nil
        }
        return GeneratorsList(
            onAdd: { addGeneratorLayer($0) },
            onDesign: designNew,
            onNewPattern: makePattern,
            onAddToSelected: selected.map { selected in
                { kind in
                    if project.addEffect(kind, toClip: selected.timelineClipID, in: selected.timelineID) == nil {
                        RefusalNotice.shared.tellUnlessJustTold(RefusalReason.addingEffect(kind, toClip: selected.timelineClipID, in: selected.timelineID, of: project))
                    }
                }
            }
        )
    }

    /// Puts a copy of a shape the project has at the playhead of the active
    /// timeline, where a new one would go, and selects it. Right over the
    /// original the two look like one, so that is said.
    private func addCopy(of shape: PlacedShape) {
        guard let created = project.addCopy(
            ofShapes: shape.clipID, in: shape.timelineID, to: activeTimelineID, from: playhead?.actionTime ?? .zero, beside: clipForNewObjects, onLayer: newObjects?.currentLayerID,
            leastSeconds: newObjects?.leastSeconds ?? 0
        ) else {
            return RefusalNotice.shared.tellUnlessJustTold("\(shape.name) couldn\u{2019}t be added to this timeline.")
        }
        selection = TimelineSelection(timelineID: activeTimelineID, layerID: created.layerID, timelineClipID: created.clipID)
        newObjects?.show(created)
        if project.isRightOver(created.clipID, shape.clipID, in: activeTimelineID) {
            RefusalNotice.shared.report("The copy of \(shape.name) is right on top of the original. The copy is the one selected.")
        }
    }

    /// Opens a shape in its designer. A designer opens on the timeline shown,
    /// so one on another timeline waits until that is.
    private func design(_ shape: PlacedShape) {
        guard shape.timelineID != activeTimelineID else { return openDesigner(of: shape) }
        awaitingDesign = shape
        onOpenTimeline(shape.timelineID)
        // Refused, the pattern it is in may be opened later for itself.
        if project.timeline(id: shape.timelineID)?.isPattern == true, !isDesigningPattern { awaitingDesign = nil }
    }

    private func openDesigner(of shape: PlacedShape) {
        graphs?.openEffectDesigner(
            .main(ofDrawing: shape.effects), KeyframeDesignerKey(timelineID: shape.timelineID, clipID: shape.clipID)
        )
    }

    /// Makes an empty pattern with the active timeline's settings and opens
    /// it.
    private func makePattern() {
        if let patternDesign { return patternDesign.makeNew(like: activeTimelineID) }
        guard let id = project.addNewPattern(like: activeTimelineID) else { return }
        onOpenTimeline(id)
    }

    /// Makes a clip of `kind` at the playhead of the active timeline, beside
    /// the selected clip or on a layer of its own
    /// (`EditingProject.addNewObject`), and selects it.
    @discardableResult
    private func addGeneratorLayer(_ kind: EffectKind, selects: Bool = true) -> UUID? {
        let start = playhead?.actionTime ?? .zero
        guard let created = project.addNewObject(
            kind, to: activeTimelineID, from: start, beside: clipForNewObjects, onLayer: newObjects?.currentLayerID,
            leastSeconds: newObjects?.leastSeconds ?? 0
        ) else {
            RefusalNotice.shared.tellUnlessJustTold("\(kind.name) couldn't be added to this timeline.")
            return nil
        }
        if selects { selection = TimelineSelection(timelineID: activeTimelineID, layerID: created.layerID, timelineClipID: created.clipID) }
        newObjects?.show(created)
        return created.clipID
    }

    /// The same, opened in the designer for its kind, which selects it.
    private func designNew(_ kind: EffectKind) {
        guard let graphs, let designer = EffectDesignerKind.designing(kind) else {
            addGeneratorLayer(kind)
            return
        }
        guard let clipID = addGeneratorLayer(kind, selects: false) else { return }
        // A step of its own, before the designer holds steps back: its
        // Cancel leaves the clip as it was made.
        history?.projectDidChange(project)
        graphs.openEffectDesigner(
            designer, KeyframeDesignerKey(timelineID: activeTimelineID, clipID: clipID),
            effect: project.clipAndLayer(clipID, in: activeTimelineID)?.clip.effects.first?.id
        )
    }

    /// SVG files don't go into the library: each becomes a clip drawing it at
    /// the playhead of the active timeline, where a new shape would go (see
    /// docs/graphic-layers.md, "SVG"). The last one made is selected; those
    /// that couldn't be read are named in one alert.
    private func addVectorLayers(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let timelineID = activeTimelineID
        let start = playhead?.actionTime ?? .zero
        Task {
            let (arts, message) = await MediaImportFlow.readVectors(urls)
            if let message { importError = message }
            let shows = timelineID == activeTimelineID
            let beside = shows ? clipForNewObjects : nil, layer = shows ? newObjects?.currentLayerID : nil, least = newObjects?.leastSeconds ?? 0
            var last: EditingProject.NewObject?
            for art in arts { last = project.addNewObject(drawing: art, to: timelineID, from: start, beside: beside, onLayer: layer, leastSeconds: least) ?? last }
            if let last, shows {
                selection = TimelineSelection(timelineID: timelineID, layerID: last.layerID, timelineClipID: last.clipID)
                newObjects?.show(last)
            }
        }
    }

    /// Puts timelines (or, with `range`, that stretch of the one timeline)
    /// on one new layer of the active one, back to back in the order given,
    /// from its start, and selects the first clip it makes.
    /// Nothing goes in when any of them can't (`canEmbed`).
    private func embed(_ timelineIDs: [UUID], range: CMTimeRange?) {
        let pieces = timelineIDs.compactMap { id -> MediaPiece? in
            guard let timeline = project.timeline(id: id) else { return nil }
            let whole = CMTimeRange(start: .zero, duration: timeline.duration)
            let played = range.map { $0.intersection(whole) } ?? whole
            return played.duration > .zero ? .timeline(id, from: played.start, to: played.end) : nil
        }
        let tone = timelineIDs.first.flatMap { project.resolvedInfo(for: .timeline($0)) }
            .map { Design.ClipTone.of($0, streams: .videoAndAudio).color }
        BrowserFlight.fly(
            FlightPicture(tone: tone ?? Design.accent), from: timelineIDs.first.map { AnyHashable(TimelineStripID(timelineID: $0)) },
            on: motionStage, toward: { $0.tracks?(.video).map { BrowserFlight.newLayer(in: $0) } }
        ) {
            place(pieces, into: activeTimelineID)
        }
    }

    /// Puts a pattern on the active timeline; a note where it can't go.
    private func embedPattern(_ id: UUID) {
        guard project.canEmbed(id, into: activeTimelineID) else {
            return RefusalNotice.shared.tell(RefusalReason.embedding(id, into: activeTimelineID, of: project))
        }
        embed([id], range: nil)
    }

    /// Puts pieces (timelines dropped on another in the Timelines tab) on
    /// one new layer at the top of `timelineID`, back to back from its
    /// start, as `embed` does for the active one. The first new clip is
    /// selected when that is the timeline being edited. Those that were
    /// clips of the clip bin leave it, in the same step. False when any of
    /// them can't go in.
    private func embed(_ pieces: [MediaPiece], into timelineID: UUID, takingFromBin binClipIDs: [UUID] = []) -> Bool {
        place(pieces, into: timelineID, takingFromBin: binClipIDs) != nil
    }

    /// Does what `embed` says, and gives the first new clip.
    private func place(_ pieces: [MediaPiece], into timelineID: UUID, takingFromBin binClipIDs: [UUID] = []) -> UUID? {
        var edited = project
        guard let result = edited.addPieces(pieces, intoTimeline: timelineID), let clipID = result.clipIDs.first else { return nil }
        edited.takeFromBin(binClipIDs)
        let before = project.timeline(id: timelineID)
        project = edited
        if timelineID == activeTimelineID {
            newObjects?.showMediaLayer(result.layerID, newTo: before)
            selection = TimelineSelection(timelineID: timelineID, layerID: result.layerID, timelineClipID: clipID)
        }
        return clipID
    }

    /// Imported files go into the library only; they reach a timeline when
    /// dragged there or added from their menu. When the project copies
    /// imports, each file is copied into its `Media/` folder first and the
    /// copy is what's imported.
    ///
    /// The panel runs on the next turn of the run loop, not inside the
    /// click that asked for it: a double-click on the list calls this from
    /// a tap gesture still taking the press, and a modal panel run there
    /// left the editor's gestures mid-press, so clicks in the panel and on
    /// the editor after it went astray until the app was switched away and
    /// back.
    private func importMedia() {
        DispatchQueue.main.async { chooseAndImport() }
    }

    private func chooseAndImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MediaImportFlow.contentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        // Starts as the project's setting, and can differ for one import.
        let copyOption = NSButton(checkboxWithTitle: "Copy into the project", target: nil, action: nil)
        copyOption.state = project.copiesMediaOnImport ? .on : .off
        copyOption.toolTip = "Off: the files stay where they are and the project refers to them there. The default is in File > Project Settings."
        if packageURL != nil {
            let accessory = NSStackView(views: [copyOption])
            accessory.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
            panel.accessoryView = accessory
            panel.isAccessoryViewDisclosed = true
        }
        guard panel.runModal() == .OK else { return }
        let vectors = MediaImportFlow.vectorFiles(panel.urls)
        addVectorLayers(vectors)
        let urls = panel.urls.filter { !vectors.contains($0) }
        guard !urls.isEmpty else { return }
        guard let copying = MediaImportFlow.filesToCopy(urls, copy: copyOption.state == .on, packageURL: packageURL) else { return }
        // At once, where the files show coming in (`ImportingClips`), not
        // only once they are in: a long file took its time with no sign.
        tab = .clips
        Task {
            _ = await MediaImportFlow.importFiles(
                urls, copying: copying, packageURL: packageURL, project: access.binding, imports: imports,
                onError: { importError = $0 }
            )
        }
    }

    /// Files dragged in from the Finder go into the library, as Import…
    /// would bring them, copied when the project copies imports. The
    /// Assets tab shows them coming in.
    private func importDropped(_ urls: [URL]) -> Bool {
        guard !MediaImportFlow.importable(urls).isEmpty else { return false }
        let vectors = MediaImportFlow.vectorFiles(urls)
        addVectorLayers(vectors)
        let urls = urls.filter { !vectors.contains($0) }
        guard !MediaImportFlow.importable(urls).isEmpty else { return true }
        tab = .clips
        Task {
            _ = await MediaImportFlow.importDropped(
                urls, packageURL: packageURL, project: access.binding, imports: imports, onError: { importError = $0 }
            )
        }
        return true
    }
}

extension View {
    /// A list in a browser tab: the sidebar's rows over the sunken well.
    func browserListStyle() -> some View {
        listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .sunken(.sunken)
    }
}

extension BrowserPanel: Equatable {
    /// Whether the browser would draw the same, so it needn't be redrawn
    /// (the editor marks it `.equatable()`). It shows nothing an effect's
    /// values decide, so dragging one doesn't redraw it. The analysis and
    /// replacement it shows are observed on their own.
    nonisolated static func == (lhs: BrowserPanel, rhs: BrowserPanel) -> Bool {
        MainActor.assumeIsolated { lhs.shown == rhs.shown && lhs.packageURL == rhs.packageURL }
    }
}
