import AppKit
import CoreMedia
import SwiftUI

extension Notification.Name {
    /// Asks the browser to show a stretch of an asset (a `MediaPiece`, the
    /// notification's object) in its Assets tab, from a timeline clip's
    /// Show in Assets. Only the browser whose project has the asset
    /// answers.
    static let revealInBrowser = Notification.Name("AnimationMeetsVideo.revealInBrowser")
}

/// Something listed in the Assets tab: a whole asset, or one of its scenes.
enum BrowserItemID: Hashable {
    case asset(UUID)
    case scene(asset: UUID, scene: String)

    var assetID: UUID {
        switch self {
        case .asset(let id), .scene(let id, _): id
        }
    }
}

/// One clip of the Assets tab as it is drawn: the asset or scene, and the
/// stretch of the asset's original time it stands for. Equatable, so rows
/// showing it can skip redrawing; the asset compares cheaply while it is
/// unchanged, its arrays sharing storage.
struct BrowserEntry: Identifiable, Equatable {
    var id: BrowserItemID
    var clip: MediaClip
    var start: CMTime
    var duration: CMTime
    /// The scene's number, for scenes.
    var sceneNumber: Int?
    var setByHand = false
    /// The opening or ending it is in (`CreditsMark.sequence`).
    var credits: UUID?

    var seconds: Double { duration.seconds }

    /// The parts of `ranges` (in the asset's original time) inside this
    /// clip, in seconds into it, joined where they overlap or touch.
    func seconds(within ranges: [CMTimeRange]) -> [SecondsSpan] {
        let from = start.seconds, to = from + seconds
        let spans = ranges.map { SecondsSpan(start: max($0.start.seconds, from) - from, end: min($0.end.seconds, to) - from) }
        // A range wholly outside the clip comes out backwards.
        return FilmstripLayout.joined(spans.filter { $0.end > $0.start })
    }

    /// As `seconds(within:)`, of stretches already in order and joined
    /// (`FilmstripLayout.joined`), in seconds of the asset. The first is
    /// found by halving: a long video has over a thousand scenes, each
    /// asking among hundreds of uses at every edit.
    func seconds(withinJoined stretches: [SecondsSpan]) -> [SecondsSpan] {
        let from = start.seconds, to = from + seconds
        var low = 0, high = stretches.count
        while low < high {
            let middle = (low + high) / 2
            if stretches[middle].end > from { high = middle } else { low = middle + 1 }
        }
        return stretches[low...].prefix { $0.start < to }.map {
            SecondsSpan(start: max($0.start, from) - from, end: min($0.end, to) - from)
        }.filter { $0.end > $0.start }
    }

    func piece(from a: Double = 0, to b: Double? = nil) -> MediaPiece {
        let timescale = max(duration.timescale, 600)
        let end = b.map { CMTimeAdd(start, CMTime(seconds: $0, preferredTimescale: timescale)) } ?? CMTimeAdd(start, duration)
        return MediaPiece(assetID: clip.id, start: CMTimeAdd(start, CMTime(seconds: a, preferredTimescale: timescale)), end: end)
    }
}

/// The browser's Assets tab: every asset as a filmstrip. A video is one
/// clip until its scenes are found, with their progress across its top,
/// and is then replaced by its scenes under its name. See docs/browser.md.
struct ClipsTab: View {
    /// The project, read and edited through an object SwiftUI doesn't
    /// watch: the tab redraws when the browser does, which compares what it
    /// shows, not at every edit (see `BrowserPanel`).
    let access: ProjectAccess
    let activeTimelineID: UUID
    @Binding var selection: TimelineSelection?
    let analysis: AssetAnalysis
    let replacement: MediaReplacementController
    let packageURL: URL?
    /// Footage to pick and scroll to, from Show in Assets; set back
    /// to nil once it is shown.
    @Binding var revealing: MediaPiece?
    /// Opens the import dialog, from a double-click off the clips.
    let onImport: () -> Void
    /// Puts a copy of one of the project's shapes at the playhead; nil to
    /// list no shapes or patterns.
    var onAddShape: ((PlacedShape) -> Void)? = nil
    /// Opens one of them in its designer, on the timeline it is on.
    var onDesignShape: ((PlacedShape) -> Void)?
    /// Puts a pattern on the active timeline.
    var onEmbedPattern: (UUID) -> Void = { _ in }
    /// Opens a timeline or pattern in the editor.
    var onOpenPattern: (UUID) -> Void = { _ in }
    /// Opens one in a window of its own; nil where there is none.
    var onOpenPatternInNewWindow: ((UUID) -> Void)?
    /// The pattern being designed, meanwhile: the others can't be opened
    /// then, nor objects deleted from outside it.
    var designedPattern: UUID?
    /// A pattern to pick and scroll to; set back to nil once shown.
    var revealingPattern: Binding<UUID?> = .constant(nil)
    /// Told what is picked each time the person picks something, for the
    /// event tests, which can't see the tab's own state.
    var onPicked: ((BrowserSelection<BrowserItemID>) -> Void)? = nil
    /// What the filter bar lets through, kept by the browser so it outlasts
    /// switching tabs; without one the tab keeps its own.
    var keywordFilter: Binding<KeywordFilter>? = nil
    /// Where the list is, from an event test that looks at it; without one
    /// the tab keeps its own.
    var listPlace: ClipsTabPlace? = nil

    @AppStorage(Preferences.thumbnailInterval) private var interval = ThumbnailInterval.all
    @AppStorage(Preferences.thumbnailSize) private var thumbnailSize = ThumbnailSize.medium
    /// Off, the pointer moving over a strip leaves the viewer alone, and a
    /// click shows the frame clicked instead.
    @AppStorage(Preferences.browserSkimming) private var skimming = true
    @AppStorage(Preferences.browserMutesAddedSound) private var mutesAddedSound = false
    @AppStorage(Preferences.browserSort) private var sort = BrowserSort.added
    /// Whether the keyword list is open under the filter bar.
    @AppStorage(Preferences.browserShowsKeywords) private var showsKeywords = false
    /// What is picked, where the arrow keys move from, and the range being
    /// dragged out.
    @State private var interaction = ClipsTabInteraction()
    /// The list's width, in steps of `widthStep`.
    @State private var width: CGFloat = 240
    @State private var height: CGFloat = 0
    @State private var sensitivityTarget: SensitivityTarget?
    @State private var creditsFinder: CreditsFinderTarget?
    /// Looking for an opening or ending just marked, before any sheet.
    @State private var creditsSearching: Task<Void, Never>?
    @State private var coverageCache = SceneCoverageCache()
    @State private var memos = Memos()
    private struct PendingScroll: Equatable {
        var item: BrowserItemID?
        var revision: Int
    }
    @State private var rowActions = ClipRowActions()
    /// A press on a clip, which the list's own clicks leave alone.
    @State private var clipPress = PressClaim()
    /// The asset whose name is being edited, in its title or heading.
    @State private var renamingAsset: UUID?
    /// The asset whose info editor is open, beside its name.
    @State private var infoAsset: UUID?
    /// The files the info editor for several is open on.
    @State private var bulkInfo: BulkInfoTarget?
    /// The headings closed over what is under them (videos', series' and
    /// seasons'), remembered with the window's view state.
    @State private var collapsed = CollapsedHeadings()
    /// Files showing their openings and endings among their scenes, for as
    /// long as the tab is up.
    @State private var showingCredits: Set<UUID> = []
    /// The clip Show in Assets, or a pick in the splitter, goes to and
    /// points out once the list has drawn what it picked; nil once there. The line is found then, since its
    /// title is a line of its own or in a row of clips side by side.
    @State private var pendingScroll: BrowserItemID?
    /// The line the arrow keys went to, scrolled into sight once the list
    /// has drawn it; nil once there.
    @State private var pendingKeyScroll: LineID?
    /// Where the list is, kept as the clips in it change.
    @State private var ownPlace = ClipsTabPlace()
    private var place: ClipsTabPlace { listPlace ?? ownPlace }
    @FocusState private var focused: Bool
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// Shows the clip under the pointer in the viewer; absent where there
    /// is no viewer to show it (previews, tests).
    @Environment(BrowserSkim.self) private var skim: BrowserSkim?
    /// Splits and merges scenes, showing what is picked here; absent where
    /// there is no editor (previews, tests).
    @Environment(SceneSplitter.self) private var splitter: SceneSplitter?
    @Environment(BeatMatchController.self) private var beatMatch: BeatMatchController?
    /// Files on their way in, listed after the clips.
    @Environment(MediaImports.self) private var imports: MediaImports?
    /// The editor's playhead, where clips are added; read as one is, not as
    /// the list draws.
    @Environment(PlayheadState.self) private var playhead: PlayheadState?
    /// Scrolls the timeline to the layer clips were added on.
    @Environment(NewObjects.self) private var newObjects: NewObjects?
    @Environment(\.stillReimport) private var stillReimport
    /// Find All's panel; absent where there is no editor (previews, tests).
    @Environment(UsesFinder.self) private var finder: UsesFinder?
    /// The shape or pattern picked after the footage, which has the keys.
    @State private var pickedObject: PickedObject?
    /// The editor's, which shapes and patterns are skimmed from.
    @Environment(NestedTimelinePreviews.self) private var nestedPreviews: NestedTimelinePreviews?
    /// The pattern to pick once its tiles are in sight.
    @State private var pickingPattern: UUID?
    /// What wiggles.
    @State private var pointedOut = PointedOut()
    /// Removing media the timelines use, waiting to be agreed to.
    @State private var pendingRemoval: RemovalRequest?
    @State private var ownFilter = KeywordFilter()
    /// What the open keyword editor puts keywords on; nil while it is shut.
    @State private var keywordTargets: [MediaPiece]?
    /// The clip a keyword being dragged is over.
    @State private var keywordDropTarget: BrowserItemID?
    /// Where the window keeps the range last picked of each clip, so it
    /// outlasts the tab; absent where nothing is kept (previews, tests).
    @Environment(\.timelineViewMemory) private var viewMemory
    /// Shows what is added flying to its clip.
    @Environment(\.motionStage) private var motionStage

    private enum PickedObject: Hashable {
        case shape(PlacedShape.ID), pattern(UUID)
    }

    /// The patterns' place in the list.
    private static let patternsID = "patterns"

    private typealias Snapshot = ClipsTabModel.Snapshot
    private typealias Line = ClipsTabModel.Line
    private typealias LineID = ClipsTabModel.LineID

    private var project: EditingProject {
        get { access.value }
        nonmutating set { access.binding.wrappedValue = newValue }
    }

    private static let padding: CGFloat = 10
    /// The list's padding either side, which its rules run out across.
    static var sidePadding: CGFloat { padding }
    /// Live resizing changes the width a point at a time; the strips are
    /// laid out again only once it has changed by this much.
    private static let widthStep: CGFloat = 4

    // MARK: - Entries

    /// The snapshot, what the timelines use and the lines, each kept until
    /// what it is worked out from changes. Most redraws are only the
    /// selection, the pointer or a key moving, which change none of them;
    /// SwiftUI doesn't watch the project, so the keys say what changed.
    @MainActor
    private final class Memos {
        let snapshot = Memo<ClipsTabModel.SnapshotKey, Snapshot>()
        /// The snapshot with only what the filter lets through.
        let filtered = Memo<FilterKey, Snapshot>()
        let used = Memo<ClipsTabModel.UsedKey, [UUID: [CMTimeRange]]>()
        let lines = Memo<ClipsTabModel.LinesKey, [Line]>()
    }

    private struct FilterKey: Equatable {
        var revision: Int
        var filter: KeywordFilter
    }

    private var filter: Binding<KeywordFilter> { keywordFilter ?? $ownFilter }

    /// What is listed, as the project is now, with only the clips the
    /// filter lets through.
    private func makeSnapshot() -> Snapshot {
        let full = makeFullSnapshot()
        let key = FilterKey(revision: memos.snapshot.revision, filter: filter.wrappedValue)
        return memos.filtered.value(for: key) { ClipsTabModel.filtered(full, by: key.filter) }
    }

    /// Everything listed, as the project is now: worked out again only when
    /// the media, the sort, the sensitivity or the scores changed.
    private func makeFullSnapshot() -> Snapshot {
        let project = project
        let key = ClipsTabModel.SnapshotKey(
            clips: project.clips, sort: sort, defaultSensitivity: project.defaultSensitivity, tracks: analysis.tracks,
            showingCredits: showingCredits
        )
        return memos.snapshot.value(for: key) {
            ClipsTabModel.makeSnapshot(clips: key.clips, sort: key.sort, tracks: key.tracks, showingCredits: key.showingCredits) { clip, track in
                coverageCache.coverage(of: clip, in: project, track: track)
            }
        }
    }

    /// The snapshot the list last drew, for clicks, drags and VoiceOver
    /// between redraws.
    private var drawnSnapshot: Snapshot { memos.filtered.latest ?? makeSnapshot() }

    private func lines(_ snapshot: Snapshot) -> [Line] {
        let project = project
        // What the project's timelines use of each asset, for the red line.
        let used = memos.used.value(for: ClipsTabModel.UsedKey(clips: project.clips, timelines: project.timelines)) {
            ClipsTabModel.usedRanges(of: project.clips, in: project)
        }
        let key = ClipsTabModel.LinesKey(
            snapshotRevision: memos.filtered.revision, usedRevision: memos.used.revision,
            width: width, interval: interval, thumbnailSize: thumbnailSize, collapsed: collapsed,
            // Read here so a shape arriving redraws the list.
            aspectsRevision: FootageAspects.shared.revision
        )
        return memos.lines.value(for: key) {
            ClipsTabModel.lines(
                snapshot: snapshot, used: used, collapsed: key.collapsed,
                // One thumbnail a clip: the clips sit side by side.
                gridWidth: key.interval == .all ? contentWidth : nil,
                layoutProvider: { layout(of: $0, in: snapshot) }
            )
        }
    }

    /// Every thumbnail the chosen height, and as wide as its footage's
    /// shape: 16:9 for sound, and for footage whose shape isn't read yet.
    private func cellSize(of entry: BrowserEntry) -> CGSize {
        let aspects = FootageAspects.shared
        let ratio = entry.clip.kind.hasPictures ? aspects.ratio(of: entry.clip.url) : nil
        return ClipsTabModel.thumbnailSize(height: thumbnailSize.height, ratio: ratio)
    }

    private func layout(of entry: BrowserEntry, in snapshot: Snapshot) -> FilmstripLayout {
        let isGrid = interval == .all
        return FilmstripLayout(
            duration: entry.seconds, interval: interval, cellSize: cellSize(of: entry),
            width: contentWidth - ClipsTabModel.pictureIndent(of: entry, inGrid: isGrid, snapshot: snapshot)
        )
    }

    /// The room across the list, which headings and pictures are set into
    /// (`ClipsTabModel.indent`).
    private var contentWidth: CGFloat { width - Self.padding * 2 }

    // MARK: - Body

    var body: some View {
        let snapshot = makeSnapshot()
        VStack(spacing: 0) {
            filterBar(snapshot)
            if showsKeywords {
                keywordShelf(snapshot)
            }
            list(snapshot)
        }
    }

    private func list(_ snapshot: Snapshot) -> some View {
        let order = snapshot.order
        let picked = interaction.picked
        pointRowActions()
        place.willDraw(
            revision: memos.snapshot.revision, sort: sort, lines: memos.lines.latest, viewHeight: height,
            prefers: { [focus = splitter?.isOpen == true ? splitter?.focus : nil] entry in
                guard let focus else { return picked.contains(entry.id) }
                return entry.clip.id == focus.assetID && entry.start < focus.end && entry.start + entry.duration > focus.start
            }
        )
        let lines = lines(snapshot)
        let rules = ClipsTabModel.rules(of: lines)
        return ScrollViewReader { scroller in
            ScrollView {
                // A file's name stays at the top while any of what is under
                // it shows, until the next one pushes it off.
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(ClipsTabModel.sections(of: lines)) { section in
                        Section {
                            ForEach(section.lines) { line in
                                placedLine(line, rule: rules[line.id], picked: picked, snapshot: snapshot)
                            }
                        } header: {
                            if let label = section.label {
                                placedLine(label, rule: rules[label.id], picked: picked, snapshot: snapshot)
                                    .pinnedLabel()
                                    .id(label.id)
                            }
                        }
                    }
                    if let imports {
                        ImportingClips(imports: imports)
                    }
                    // Keywords are footage's, so a filter hides these.
                    if let onAddShape, !filter.wrappedValue.isActive {
                        VStack(alignment: .leading, spacing: Design.Space.group) {
                            ShapeAssets(timelineID: activeTimelineID, width: contentWidth, actions: shapeActions(add: onAddShape))
                            PatternAssets(designed: designedPattern, width: contentWidth, actions: patternActions, revealing: $pickingPattern)
                                .id(Self.patternsID)
                        }
                        .padding(.top, Design.Space.step)
                    }
                }
                .environment(pointedOut)
                .coordinateSpace(.named(ClipsTabPlace.space))
                .edgeAutoScroll(place.scroller)
                // Show in Assets goes there once the list has drawn
                // what it picked, which on switching to the tab is only now:
                // in one step, and not at all when it is in view. A still just
                // made may be asked for before it is listed: again once the
                // list has changed.
                .task(id: PendingScroll(item: pendingScroll, revision: pendingScroll == nil ? 0 : memos.lines.revision)) {
                    let lines = memos.lines.latest ?? []
                    guard let item = pendingScroll, let target = ClipsTabModel.lineID(of: item, in: lines) else { return }
                    if !place.shows(item, in: lines, viewHeight: height) { scroller.scrollTo(target, anchor: .center) }
                    pointedOut.point(at: item)
                    pendingScroll = nil
                }
                .task(id: revealingPattern.wrappedValue) {
                    guard let pattern = revealingPattern.wrappedValue else { return }
                    // Which hides them.
                    if filter.wrappedValue.isActive { filter.wrappedValue.clear() }
                    scroller.scrollTo(Self.patternsID, anchor: .bottom)
                    pickingPattern = pattern
                    pointedOut.point(at: pattern)
                    revealingPattern.wrappedValue = nil
                }
                // No further than it takes, and at once: a key held down
                // would leave an animation behind.
                .task(id: pendingKeyScroll) {
                    guard let line = pendingKeyScroll else { return }
                    let target = place.target(toShow: line, in: memos.lines.latest ?? [], viewHeight: height)
                    scroller.scrollTo(target.line, anchor: target.anchor)
                    pendingKeyScroll = nil
                }
                .padding(.horizontal, Self.padding)
                .padding(.bottom, Design.Space.group)
                // Clicking off the clips, below them included, picks nothing;
                // a double-click there imports media. These taps hear clicks
                // on the clips too, which the clips have already acted on.
                .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    if !clipPress.isClaimed { onImport() }
                }
                .onTapGesture {
                    guard !clipPress.isClaimed else { return }
                    focused = true
                    splitter?.close()
                    interaction.picked.clear()
                }
            }
            .overlay {
                if filter.wrappedValue.isActive, snapshot.entries.isEmpty {
                    ContentUnavailableView {
                        Label("No clips match", systemImage: "tag")
                    } description: {
                        Text("No clip has every keyword picked and the text searched for.")
                    } actions: {
                        Button("Show All") { filter.wrappedValue.clear() }
                            .help("Clear the keywords and the search")
                    }
                }
            }
            .background {
                if let skim {
                    PlayFollower(line: { playingLine(skim) }, scroll: { line in
                        let target = place.target(toShow: line, in: memos.lines.latest ?? [], viewHeight: height)
                        withAnimation(Design.Motion.respecting(Design.Motion.glide)) { scroller.scrollTo(target.line, anchor: target.anchor) }
                    })
                }
            }
            // Something asked to be shown goes first.
            .onChange(of: memos.lines.revision) { _, _ in
                guard pendingScroll == nil, pendingKeyScroll == nil else {
                    place.release()
                    return
                }
                place.settle(in: lines, viewHeight: height) { scroller.scrollTo($0, anchor: $1) }
            }
            .onChange(of: revealing, initial: true) { _, piece in
                guard let piece else { return }
                revealing = nil
                reveal(piece)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            let stepped = ($0.width / Self.widthStep).rounded(.down) * Self.widthStep
            if stepped != width { width = stepped }
            height = $0.height
        }
        .focusable()
        .focused($focused)
        .listFocus(of: .browser, $focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .escape, .delete, .deleteForward, "i", "o", "x", "e", "k"]) { press in
            handleKey(press, snapshot: snapshot) ? .handled : .ignored
        }
        // Delete and Select All in the Edit menu, while the browser is the
        // active panel (see `EditCommands`).
        .focusedSceneValueUnlessDrafting(\.browserEditActions, EditMenuActions(
            delete: {
                switch pickedObject {
                case .some where designedPattern != nil:
                    RefusalNotice.shared.tell("Finish the pattern being designed before deleting shapes or patterns.")
                case .shape(let id):
                    // As it is now, which may be since it was picked.
                    if let shape = project.placedShapes(activeIn: activeTimelineID).first(where: { $0.id == id }) { delete(shape) }
                case .pattern(let id): deletePattern(id)
                case nil: if !removeSelection(snapshot) { refuseRemovingScenes() }
                }
            },
            // Every clip listed: a collapsed video whole, under its name.
            selectAll: { interaction.picked.selectAll(in: snapshot.order) },
            state: [AnyHashable(picked.revision), AnyHashable(memos.filtered.revision), AnyHashable(collapsed), AnyHashable(pickedObject)]
        ))
        .focusedSceneValueUnlessDrafting(\.assetMenu, menuBarMenu(snapshot))
        // Leaving the browser gives the viewer back to the timeline; so does
        // leaving it from the keyboard. Without skimming, a frame clicked
        // stays shown until the browser loses the keyboard, so the pointer
        // can go to look at it, or until another panel is clicked or the
        // timeline plays (`BrowserSkimEnding`) or is skimmed: the timeline
        // never takes the keyboard. Another tab shown in its place ends it too.
        .onPointerLeaving {
            if skimming { skim?.end() }
        }
        // A shape or pattern picked in the list has the keys itself.
        .onChange(of: focused || pickedObject != nil) { _, focused in
            // Lost to the clip bin, whose clip may be playing by now.
            if !focused, !ClipBinDrawer.isPlaying(in: skim) { skim?.end() }
        }
        .onDisappear {
            skim?.end()
            skim?.keyboardClip = nil
        }
        .onChange(of: order) { _, order in
            interaction.picked.keep(only: order)
            showSplitterPicks(in: snapshot)
            coverageCache.keep(only: Set(project.clips.map(\.id)))
        }
        // Clips gone, or made shorter (a replacement file), since their
        // ranges were picked: whenever what is listed is worked out again.
        .onChange(of: memos.filtered.revision) { _, _ in
            interaction.picked.keep(only: order)
            showSplitterPicks(in: snapshot)
            ClipsTabModel.keepRanges(&interaction.picked, snapshot: snapshot)
            // A keyword renamed or taken off every clip can't stay picked.
            let names = project.keywordNames
            if filter.wrappedValue.keywordCount > 0 { filter.wrappedValue.keep(only: names) }
        }
        // The ranges picked before, of this project: as the tab opens, and
        // as the window's project opens, which reads them from its package.
        .onChange(of: project.id, initial: true) { _, _ in
            collapsed = CollapsedHeadings(
                ids: viewMemory?.browser.collapsedClips ?? [], groups: viewMemory?.browser.collapsedGroups ?? []
            )
            interaction.picked.remember(viewMemory?.browser.clipRanges ?? [:])
            ClipsTabModel.keepRanges(&interaction.picked, snapshot: snapshot)
        }
        // Scenes hidden can't stay picked, where nothing shows them,
        // unless the whole video is, which its name shows.
        .onChange(of: collapsed) { _, collapsed in
            interaction.picked.keep(only: ClipsTabModel.keptWhenCollapsing(drawnSnapshot, collapsed: collapsed, picked: interaction.picked))
            viewMemory?.updateBrowser {
                $0.collapsedClips = collapsed.ids
                $0.collapsedGroups = collapsed.groups
            }
        }
        // Only what the person picks: a scene renamed by an edit dropping
        // out of the selection leaves the splitter where it is.
        .onChange(of: picked.revision) { _, _ in
            let ranged = ClipsTabModel.rangeEntries(picked: interaction.picked, snapshot: snapshot).map(\.id)
            let ids = ranged.isEmpty ? interaction.picked.ordered(in: order) : ranged
            let focus = ClipsTabModel.splitterFocus(for: ids, snapshot: snapshot)
            splitter?.follow(focus, selecting: focus.map { ClipsTabModel.sceneIDs(ids, of: $0.assetID) } ?? [])
            let spans = interaction.picked.rangeSpans
            viewMemory?.updateBrowser { $0.clipRanges = spans }
            onPicked?(interaction.picked)
        }
        // What is picked in the splitter is picked here, and pointed out
        // when the person picked it there.
        .onChange(of: splitter?.lead) { _, lead in
            guard let lead, let focus = splitter?.focus else { return }
            if lead.isPick { collapsed.ids.remove(focus.assetID) }
            guard let first = showSplitterPicks(in: snapshot), lead.isPick else { return }
            pendingScroll = first
        }
        .removalConfirmation($pendingRemoval, finder: finder)
        .sheet(item: $bulkInfo) { target in
            let current = project
            BulkInfoEditor(
                clips: target.assetIDs.compactMap { current.mediaClip(id: $0) }, seriesNames: current.seriesNames,
                onApply: { edit in project.editInfo(ofAssets: target.assetIDs, edit) },
                onReadNames: { readEpisodes(fromNamesOf: target.assetIDs) }
            )
        }
        .sheet(item: $sensitivityTarget) { target in
            SensitivitySheet(project: access.binding, target: target, track: analysis.tracks[target.assetID])
        }
        .sheet(item: $creditsFinder) { target in
            let search = target.search
            CreditsFinderSheet(
                target: target, clips: Dictionary(project.clips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                onMark: { marks in
                    project.markCredits(search.kind, marks, sequence: search.sequence)
                    // Scenes picked there may be hidden now.
                    interaction.picked.clear()
                }
            )
        }
        .onDisappear { creditsSearching?.cancel() }
        .sunken(.sunken)
    }

    // MARK: - Show in Assets

    /// Picks the clips of the scenes picked in the splitter, while that is
    /// where the last pick was made: the first of them.
    @discardableResult
    private func showSplitterPicks(in snapshot: Snapshot) -> BrowserItemID? {
        guard let splitter, splitter.isOpen, splitter.lead != nil, let focus = splitter.focus else { return nil }
        let ids = ClipsTabModel.entryIDs(of: focus.assetID, in: splitter.pickedStretches, snapshot: snapshot)
        guard interaction.picked.items != Set(ids) else { return ids.first }
        interaction.picked.mirror(ids)
        onPicked?(interaction.picked)
        return ids.first
    }

    /// Picks the footage a timeline clip plays (see
    /// `ClipsTabInteraction.revealSelection`) and points it out.
    private func reveal(_ piece: MediaPiece) {
        // Scenes hidden under their heading are shown to be picked, as is
        // a file under its season's and series'.
        collapsed.ids.remove(piece.assetID)
        if let clip = project.mediaClip(id: piece.assetID) {
            collapsed.groups.subtract(ClipsTabModel.allGroupKeys(of: clip))
        }
        // So are clips the filter hides: the filter goes.
        if filter.wrappedValue.isActive, makeSnapshot().listed[piece.assetID] == nil {
            filter.wrappedValue.clear()
        }
        // So is an opening or ending, where it is listed, or else among the
        // file's own scenes.
        let range = CMTimeRange(start: piece.start, end: piece.end)
        let credits = makeSnapshot().entriesByAsset[piece.assetID]?.filter {
            $0.credits != nil && TimeRanges.overlap($0.timeRange, range) > .zero
        } ?? []
        for entry in credits {
            if let sequence = makeSnapshot().creditsOf[entry.id] { collapsed.ids.remove(sequence) } else { showingCredits.insert(piece.assetID) }
        }
        guard let first = interaction.revealSelection(for: piece, snapshot: makeSnapshot()) else { return }
        pendingScroll = first
    }

    // MARK: - Rows

    /// Points the rows' actions at this redraw's state: rows that aren't
    /// drawn again keep the same object, so they act on it too.
    private func pointRowActions() {
        skim?.keyboardClip = { [interaction, drawnSnapshot] in
            if let object = pickedObject { return objectSkimTarget(object).map { ($0, 0) } }
            guard let entry = interaction.keyboardEntry(drawnSnapshot) else { return nil }
            let start = ClipsTabModel.rangePart(of: entry, picked: interaction.picked, snapshot: drawnSnapshot)?.span.start ?? 0
            return (skimTarget(entry), entry.snapped(start))
        }
        rowActions.perform = { action, entry in perform(action, on: entry) }
        rowActions.isRenaming = { renamingAsset == $0 }
        rowActions.isEditingInfo = { infoAsset == $0 }
        rowActions.seriesNames = { project.seriesNames }
        rowActions.infoClips = { infoClips(for: $0) }
        rowActions.pressBegan = { entry, layout, point, flags in
            clipPress.claim()
            focused = true
            splitter?.close()
            return interaction.pressBegan(entry: entry, layout: layout, point: point, flags: flags, snapshot: drawnSnapshot)
        }
        rowActions.pressed = { press, entry, layout in
            let effect = interaction.pressed(press, entry: entry, layout: layout, snapshot: drawnSnapshot, skimming: skimming)
            switch effect {
            case .none: break
            case .skim(let entry, let seconds): skim(entry, at: seconds)
            case .open(let entry): design(entry)
            }
        }
        rowActions.dragText = { entry, layout, point, flags in dragText(entry, layout: layout, at: point, flags: flags) }
        rowActions.isOnHandle = { entry, layout, point in
            interaction.fixedEnd(entry: entry, layout: layout, at: point, snapshot: drawnSnapshot) != nil
        }
        rowActions.hover = { entry, layout, point in
            if skimming, let point { skim(entry, at: layout.seconds(at: point)) }
        }
        rowActions.keyword = { event, entry in
            switch event {
            case .entered: keywordDropTarget = entry.id
            case .exited: if keywordDropTarget == entry.id { keywordDropTarget = nil }
            case .dropped(let name):
                keywordDropTarget = nil
                dropKeyword(name, on: entry)
            }
        }
    }

    /// Opens what a clip in the browser is worked on in: a video's scenes,
    /// or the one double-clicked, in Split Scenes, and a song in Beat
    /// Match. A still has neither.
    private func design(_ entry: BrowserEntry) {
        switch entry.clip.kind {
        case .video:
            splitter?.show(
                ClipsTabModel.splitterFocus(for: [entry.id], snapshot: drawnSnapshot),
                selecting: ClipsTabModel.sceneIDs([entry.id], of: entry.clip.id)
            )
        case .audio: beatMatch?.open(assetID: entry.clip.id, in: project)
        case .image: break
        }
    }

    private func splitScenes(of clip: MediaClip) {
        splitter?.show(SceneSplitter.Focus(assetID: clip.id, start: .zero, end: clip.sourceEnd))
    }

    private func perform(_ action: ClipRowActions.Action, on entry: BrowserEntry) {
        switch action {
        case .select:
            interaction.picked.click(entry.id)
        case .mouseDown:
            clipPress.claim()
            focused = true
            guard !rowActions.isOverRowButton else { return }
            // A scene picked is the end of splitting; an episode's name
            // turns the splitter to that episode.
            if entry.sceneNumber != nil || entry.clip.kind != .video { splitter?.close() }
            interaction.click(entry.id, flags: ClickKeys.current, snapshot: drawnSnapshot)
            // Not one that picks a word of a name being typed.
            if ClickKeys.clickCount == 2, ClickKeys.current.isEmpty, renamingAsset != entry.clip.id { design(entry) }
        case .design:
            design(entry)
        case .addToTimeline:
            addToTimeline(ClipsTabModel.piecesToAdd(from: entry.id, snapshot: drawnSnapshot, picked: interaction.picked), from: entry.id)
        case .addToClipBin:
            addToClipBin(ClipsTabModel.piecesToAdd(from: entry.id, snapshot: drawnSnapshot, picked: interaction.picked))
        case .skimForward:
            skimStep(entry, seconds: 1)
        case .skimBack:
            skimStep(entry, seconds: -1)
        case .setRangeStart:
            interaction.setRangeEnd(.start, of: entry, skim: skimState, snapshot: drawnSnapshot)
        case .setRangeEnd:
            interaction.setRangeEnd(.end, of: entry, skim: skimState, snapshot: drawnSnapshot)
        case .rename:
            renamingAsset = entry.clip.id
        case .removeFromProject:
            if entry.sceneNumber != nil || !removeFromProject([entry.clip.id]) { refuseRemovingScenes() }
        case .findAll:
            findAll(findQuery(for: entry))
        case .editKeywords:
            editKeywords(ClipsTabModel.keywordTargets(from: entry.id, picked: interaction.picked, snapshot: drawnSnapshot))
        case .matchFrameRate:
            matchOpenTimeline(to: entry.clip)
        case .markCredits(let kind):
            // Without the menu's choice: what it offers first, else a new
            // one. Another is begun from the menu.
            let target = ClipsTabModel.creditsTarget(from: entry.id, picked: interaction.picked, snapshot: drawnSnapshot)
            let sequence = project.creditsChoices(
                kind, forAsset: entry.clip.id, range: target.map { CMTimeRange(start: $0.start, end: $0.end) }
            ).first { $0.effect != .moves }?.id
            markCredits(kind, sequence: sequence, on: target)
        case .addToCredits(let kind, let sequence):
            markCredits(kind, sequence: sequence, on: ClipsTabModel.creditsTarget(
                from: entry.id, picked: interaction.picked, snapshot: drawnSnapshot
            ))
        case .excludeCredits:
            excludeCredits(entry, ClipsTabModel.creditsTarget(from: entry.id, picked: interaction.picked, snapshot: drawnSnapshot))
        case .setRenaming(let editing):
            renamingAsset = editing ? entry.clip.id : nil
        case .commitName(let name):
            project.renameMedia(entry.clip.id, to: name)
        case .editInfo:
            let assets = ClipsTabModel.assetsForInfo(from: entry.id, picked: interaction.picked, snapshot: drawnSnapshot)
            if assets.count > 1 { editInfo(ofAssets: assets) } else { editInfo(of: entry.clip.id) }
        case .setEditingInfo(let open):
            infoAsset = open ? entry.clip.id : nil
        case .commitInfo(let ids, let edit):
            project.editInfo(ofAssets: ids, edit)
        }
    }

    /// A clip's title, with its menu and what VoiceOver reads and does with
    /// the clip around it, in that order. Those follow the whole selection,
    /// so they are applied here at every redraw rather than kept in the row;
    /// the actions go through `rowActions` like the row's own.
    private func title(
        _ entry: BrowserEntry, isUsed: Bool, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot
    ) -> some View {
        let part = ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot)
        let isSelected = picked.contains(entry.id) || part != nil
        let actions = rowActions
        // In two parts: as one, the compiler gives up on its type.
        let row = ClipTitleRow(
            entry: entry, isSelected: isSelected, nameIsSelected: isSelected && picked.range == nil,
            isRenaming: entry.sceneNumber == nil && renamingAsset == entry.clip.id,
            isEditingInfo: entry.sceneNumber == nil && infoAsset == entry.clip.id,
            isUnderSeason: ClipsTabModel.isUnderSeason(entry.clip, snapshot: snapshot),
            analysis: analysis, replacement: replacement, actions: actions
        )
        .equatable()
        .contextMenu { DeferredMenu { menu(for: entry, snapshot: snapshot) } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityName(entry, isUsed: isUsed, range: part))
        .accessibilityValue(isSelected ? "selected" : "")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { actions.perform(.select, entry) }
        return row
            .accessibilityAction(named: "Add to Timeline") { actions.perform(.addToTimeline, entry) }
            .accessibilityAction(named: "Add to Clip Bin") { actions.perform(.addToClipBin, entry) }
            .accessibilityAction(named: "Skim Forward") { actions.perform(.skimForward, entry) }
            .accessibilityAction(named: "Skim Back") { actions.perform(.skimBack, entry) }
            .accessibilityAction(named: "Set Range Start") { actions.perform(.setRangeStart, entry) }
            .accessibilityAction(named: "Set Range End") { actions.perform(.setRangeEnd, entry) }
            .accessibilityAction(named: "Rename") { actions.perform(.rename, entry) }
            .accessibilityAction(named: "Edit Info") { actions.perform(.editInfo, entry) }
            .accessibilityAction(named: "Remove from Project") { actions.perform(.removeFromProject, entry) }
            .accessibilityAction(named: "Find All") { actions.perform(.findAll, entry) }
            .accessibilityAction(named: "Edit Keywords") { actions.perform(.editKeywords, entry) }
            .accessibilityActions {
                if entry.clip.kind == .video { Button("Split Scenes") { actions.perform(.design, entry) } }
                if entry.clip.kind == .audio { Button("Beat Match") { actions.perform(.design, entry) } }
            }
            .modifier(FrameRateAction(clip: entry.clip) { actions.perform(.matchFrameRate, entry) })
            .modifier(CreditsActions(
                isVideo: entry.clip.kind == .video, isCredits: entry.credits != nil, adds: creditsAdding(entry),
                onMark: { actions.perform(.markCredits($0), entry) }, onAdd: { actions.perform(.addToCredits($0.kind, $0.id), entry) },
                onExclude: { actions.perform(.excludeCredits, entry) }
            ))
    }

    private func accessibilityName(_ entry: BrowserEntry, isUsed: Bool, range: ClipsTabModel.RangePart?) -> String {
        var parts = [entry.sceneNumber.map { "Scene \($0) of \(entry.clip.name)" } ?? entry.clip.name]
        if entry.sceneNumber == nil {
            if let info = entry.clip.info.spokenLabel { parts.append(info) }
            if let summary = entry.clip.info.summary { parts.append(summary) }
        }
        parts.append(ClipsTabModel.durationText(entry))
        if isUsed { parts.append("used in a timeline") }
        let keywords = entry.keywordNames
        if !keywords.isEmpty { parts.append("keywords \(keywords.joined(separator: ", "))") }
        if let range {
            parts.append("range \(ClipsTabModel.timecode(range.span.start, entry)) to \(ClipsTabModel.timecode(range.span.end, entry))")
            if range.runsOn.contains(.before) { parts.append("continued from the scene before") }
            if range.runsOn.contains(.after) { parts.append("continues into the next scene") }
        }
        return parts.joined(separator: ", ")
    }

    /// An asset's name, edited in place while `renamingAsset` names it.
    private func assetName(_ clip: MediaClip, isSelected: Bool?) -> some View {
        InlineNameField(
            name: clip.name,
            isEditing: Binding(
                get: { renamingAsset == clip.id },
                set: { editing in renamingAsset = editing ? clip.id : nil }
            ),
            isSelected: isSelected,
            onCommit: { project.renameMedia(clip.id, to: $0) }
        )
    }

    /// A line of the list, saying where it is (`ClipsTabPlace`).
    private func placedLine(
        _ line: Line, rule: ClipsTabModel.Rule?, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot
    ) -> some View {
        lineView(line, rule: rule, picked: picked, snapshot: snapshot)
            .ruled(rule)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ClipsTabPlace.space)) } action: { place.frames[line.id] = $0 }
            .onAppear { place.shown.insert(line.id) }
            .onDisappear { place.shown.remove(line.id) }
    }

    /// One line of the list, with the room around it, set in under the
    /// headings over it.
    private func lineView(
        _ line: Line, rule: ClipsTabModel.Rule?, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot
    ) -> some View {
        lineContent(line, rule: rule, picked: picked, snapshot: snapshot)
            .padding(.leading, ClipsTabModel.indent(of: line, snapshot: snapshot))
    }

    @ViewBuilder
    private func lineContent(
        _ line: Line, rule: ClipsTabModel.Rule?, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot
    ) -> some View {
        switch line {
        case .group(let group):
            // A series stands well clear of what is over it; a season
            // sits close under its series' name (where it has no rule)
            // and close over its first file, and further from the file
            // of the season before.
            groupHeading(group, picked: picked, snapshot: snapshot)
                .padding(.top, group.level == .series ? Design.Space.rail : rule == nil ? Design.Space.close : Design.Space.group)
        case .heading(let clip, let count):
            heading(
                clip, sceneCount: count, shown: snapshot.listed[clip.id]?.count ?? count,
                isSelected: ClipsTabModel.isWhollyPicked(clip.id, snapshot: snapshot, picked: picked)
            )
                .padding(.top, Design.Space.group)
        case .credits(let block):
            creditsHeading(block, picked: picked)
                .padding(.top, Design.Space.group)
        case .title(let entry, let isUsed):
            title(entry, isUsed: isUsed, picked: picked, snapshot: snapshot)
                .padding(.top, Design.Space.step)
                .padding(.bottom, Design.Space.tight)
        case .strip(let entry, let layout, let row, let used):
            if line.startsEntry {
                // A scene's first row, under its number where its title
                // line would be.
                badgedStrip(entry, layout: layout, used: used, picked: picked, snapshot: snapshot)
                    .padding(.top, Design.Space.step)
                    .padding(.bottom, FilmstripLayout.rowSpacing)
            } else if row == 0 {
                stripRow(entry, layout: layout, row: row, used: used, picked: picked, snapshot: snapshot)
                    .pointedOut(entry.id)
                    .padding(.bottom, FilmstripLayout.rowSpacing)
            } else {
                stripRow(entry, layout: layout, row: row, used: used, picked: picked, snapshot: snapshot)
                    .padding(.bottom, FilmstripLayout.rowSpacing)
            }
        case .grid(let cells):
            BrowserGridRow(inputs: ClipsTabModel.GridRowInputs(
                cells: cells, picked: picked, listRevision: memos.filtered.revision, keywords: project.keywordList,
                activeTimelineID: activeTimelineID, renaming: renamingAsset, editingInfo: infoAsset, keywordTarget: keywordDropTarget
            )) {
                gridRow(cells, picked: picked, snapshot: snapshot)
            }
            .equatable()
        case .note(_, let note):
            Text(note)
                .font(Design.Typeface.label)
                .foregroundStyle(Design.statusWarning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A video's name over its scenes: not a clip itself, but where the
    /// video's own menu is. A click on it picks the whole file, every
    /// scene listed, shown or collapsed: with Command beside what is
    /// picked, with Shift the run to it. Its name is in the selection's
    /// color while the whole file is picked.
    private func heading(_ clip: MediaClip, sceneCount: Int, shown: Int, isSelected: Bool) -> some View {
        let isOpen = !collapsed.ids.contains(clip.id)
        let count: String = shown < sceneCount ? "\(shown) of \(sceneCount) scenes" : sceneCount == 1 ? "1 scene" : "\(sceneCount) scenes"
        let hiddenCredits = ClipsTabModel.hiddenCredits(of: clip, snapshot: drawnSnapshot)
        let scenesValue = ([count + (isOpen ? ", shown" : ", hidden")]
            + hiddenCredits.map { "\($0.name.lowercased()) listed apart" }).joined(separator: ", ")
        // The chevron stands apart from the name, clear of the box set
        // around the name while it is selected; what goes under the name
        // lines up with it, not with the chevron.
        return HStack(alignment: .firstTextBaseline, spacing: ClipsTabModel.chevronGap) {
            DisclosureChevron(
                isExpanded: isOpen, label: "Scenes of \(clip.name)",
                help: isOpen ? "Hide the scenes of \(clip.name)" : "Show the scenes of \(clip.name)",
                toggleAll: { toggleAll(like: .heading(clip.id)) }
            ) { toggleScenes(of: clip.id) }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .onHover { rowActions.isOverRowButton = $0 }
            VStack(alignment: .leading, spacing: 2) {
                FileNameLine(
                    clip: clip, keywords: clip.keywordNames(in: clip.wholeRange), isSelected: isSelected,
                    isUnderSeason: ClipsTabModel.isUnderSeason(clip, snapshot: drawnSnapshot), hiddenCredits: hiddenCredits,
                    // Renamed from its menu, so a click on it only picks.
                    name: { assetName(clip, isSelected: nil).font(Design.Typeface.label.weight(.semibold)) },
                    infoButton: {
                        FileInfoButton(
                            clip: clip,
                            isPresented: Binding(get: { infoAsset == clip.id }, set: { infoAsset = $0 ? clip.id : nil }),
                            clips: { infoClips(for: clip.id) },
                            seriesNames: { project.seriesNames },
                            onCommit: { ids, edit in project.editInfo(ofAssets: ids, edit) }
                        )
                        .fixedSize()
                        .onHover { rowActions.isOverRowButton = $0 }
                    }
                )
                AssetStatusLine(analysis: analysis, replacement: replacement, clip: clip)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // On the press, with the keys held, as a clip's line takes it: a
        // tap gesture lost Command and Shift, and quick clicks.
        .onMouseDown(outset: ClipTitleRow.clickOutset) { clicks in
            clipPress.claim()
            focused = true
            guard !rowActions.isOverRowButton else { return }
            pickWhole(clip.id, flags: ClickKeys.current)
            if clicks == 2, ClickKeys.current.isEmpty, renamingAsset != clip.id { splitScenes(of: clip) }
        }
        .contextMenu {
            DeferredMenu {
                Button("Add Whole Clip to Timeline") {
                    addWhole(clip)
                }
                Button(isOpen ? "Hide Scenes" : "Show Scenes") { toggleScenes(of: clip.id) }
                findAllButton([findQuery(for: clip)])
                keywordMenu([wholePiece(of: clip)])
                frameRateMenu(clip)
                creditsItems(clip)
                assetMenu(clip)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
        // The count isn't on screen; VoiceOver still says it.
        .accessibilityValue(scenesValue)
        .accessibilityAction(named: "Select Whole File") { pickWhole(clip.id, flags: []) }
        .accessibilityAction(named: "Split Scenes") { splitScenes(of: clip) }
        .accessibilityAction(named: isOpen ? "Hide Scenes" : "Show Scenes") { toggleScenes(of: clip.id) }
        .accessibilityAction(named: "Add Whole Clip to Timeline") {
            addWhole(clip)
        }
        .accessibilityAction(named: "Rename") { renamingAsset = clip.id }
        .accessibilityAction(named: "Edit Info") { editInfo(of: clip.id) }
        .accessibilityAction(named: "Remove from Project") { if !removeFromProject([clip.id]) { refuseRemovingScenes() } }
        .accessibilityAction(named: "Find All") { findAll(findQuery(for: clip)) }
        .accessibilityAction(named: "Edit Keywords") { editKeywords([wholePiece(of: clip)]) }
        .modifier(FrameRateAction(clip: clip) { matchOpenTimeline(to: clip) })
    }

    /// An opening or ending over its scenes, as a video's name is over its
    /// own: which, the episodes that have it, and at the far end the one
    /// its footage is from. A click picks every scene of it.
    private func creditsHeading(_ block: CreditsBlock, picked: BrowserSelection<BrowserItemID>) -> some View {
        let sequence = block.sequence
        let line = LineID.credits(sequence.id, source: block.source.id)
        let isOpen = !collapsed.contains(line)
        let isSelected = picked.range == nil && block.entries.allSatisfy { picked.contains($0.id) }
        let source = block.source.info.label ?? block.source.name
        let addWhole = { addToTimeline(block.pieces, from: block.entries.first?.id) }
        let kind = sequence.kind.name
        let pick = { (flags: NSEvent.ModifierFlags) in
            interaction.pick(line, flags: flags, snapshot: drawnSnapshot)
        }
        return HStack(alignment: .firstTextBaseline, spacing: ClipsTabModel.chevronGap) {
            DisclosureChevron(
                isExpanded: isOpen, label: "Scenes of \(sequence.title)",
                help: isOpen ? "Hide the scenes of \(sequence.title)" : "Show the scenes of \(sequence.title)",
                toggleAll: { toggleAll(like: line) }
            ) { toggleScenes(of: sequence.id) }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .onHover { rowActions.isOverRowButton = $0 }
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.step) {
                Text(sequence.title)
                    .font(Design.Typeface.label.weight(.semibold))
                    .foregroundStyle(Design.textPrimary)
                    .fixedSize()
                Text(sequence.span)
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textSecondary)
                    .lineLimit(1)
            }
            .fileNameBox(isSelected: isSelected)
            Spacer(minLength: 0)
            Text("from \(source)")
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .lineLimit(1)
                .help("Its footage is taken from \(block.source.name), the first file that has it")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onMouseDown(outset: ClipTitleRow.clickOutset) { clicks in
            clipPress.claim()
            focused = true
            guard !rowActions.isOverRowButton else { return }
            pick(ClickKeys.current)
            if clicks == 2, ClickKeys.current.isEmpty { toggleScenes(of: sequence.id) }
        }
        .contextMenu {
            Button("Add Whole \(kind) to Timeline", action: addWhole)
            Button(isOpen ? "Hide Scenes" : "Show Scenes") { toggleScenes(of: sequence.id) }
            Divider()
            Button("Find in Other Episodes…") { findCredits(block) }
            Button(sequence.members.count > 1 ? "Remove \(kind) Mark from \(sequence.members.count) Files" : "Remove \(kind) Mark") {
                project.removeCredits(sequence.id)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind) \(sequence.label), from \(source)")
        .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
        .accessibilityValue("\(block.entries.count == 1 ? "1 scene" : "\(block.entries.count) scenes")\(isOpen ? ", shown" : ", hidden")")
        .accessibilityAction(named: "Select All Scenes") { pick([]) }
        .accessibilityAction(named: isOpen ? "Hide Scenes" : "Show Scenes") { toggleScenes(of: sequence.id) }
        .accessibilityAction(named: "Add Whole \(kind) to Timeline", addWhole)
        .accessibilityAction(named: "Find in Other Episodes") { findCredits(block) }
        .accessibilityAction(named: "Remove \(kind) Mark") { project.removeCredits(sequence.id) }
    }

    /// In a video's menu: showing its openings and endings among its
    /// scenes, and taking their marks off it.
    @ViewBuilder
    private func creditsItems(_ clip: MediaClip) -> some View {
        if !clip.credits.isEmpty {
            let isShowing = showingCredits.contains(clip.id)
            Divider()
            // The file the footage is listed from lists it there.
            if isShowing || clip.credits.contains(where: { mark in
                drawnSnapshot.entriesByAsset[clip.id]?.contains { $0.credits == mark.sequence && drawnSnapshot.creditsOf[$0.id] == nil } == true
            }) {
                Button(isShowing ? "Hide Opening and Ending" : "Show Opening and Ending Here") {
                    if isShowing { showingCredits.remove(clip.id) } else { showingCredits.insert(clip.id) }
                }
            }
            let marks = clip.credits.enumerated().filter { index, mark in
                !clip.credits[..<index].contains { $0.sequence == mark.sequence }
            }.map(\.element)
            let titles = Dictionary(
                CreditsKind.allCases.flatMap { project.creditsSequences($0, forAsset: clip.id) }.map { ($0.id, $0.title) },
                uniquingKeysWith: { first, _ in first }
            )
            ForEach(marks, id: \.sequence) { mark in
                Button("Remove \(titles[mark.sequence] ?? mark.kind.name) Mark at \(ClipsTabModel.clock(mark.range.start.seconds))") {
                    project.removeCredits(mark.sequence, fromAsset: clip.id)
                }
            }
            Divider()
        }
    }

    /// Mark as Opening and Mark as Ending, for what `entry` is picked with.
    @ViewBuilder
    private func creditsMenu(_ entry: BrowserEntry, snapshot: Snapshot) -> some View {
        if entry.clip.kind == .video {
            let target = ClipsTabModel.creditsTarget(from: entry.id, picked: interaction.picked, snapshot: snapshot)
            let project = project
            CreditsMenu(
                choices: { project.creditsChoices($0, forAsset: entry.clip.id, range: target.map { CMTimeRange(start: $0.start, end: $0.end) }) },
                canMark: target != nil,
                partOf: entry.credits.flatMap { sequence in
                    CreditsKind.allCases.lazy.flatMap { project.creditsSequences($0, forAsset: entry.clip.id) }.first { $0.id == sequence }?.title
                },
                onMark: { markCredits($0, sequence: $1, on: target) }, onExclude: { excludeCredits(entry, target) }
            )
        }
    }

    /// The sequences `entry` runs up to or on from in its own video, which
    /// VoiceOver offers to add it to. Looked up by name only where it does.
    private func creditsAdding(_ entry: BrowserEntry) -> [CreditsSequence] {
        let clip = entry.clip
        let touched = Set(clip.credits.map(\.sequence).filter { clip.creditsTouch($0, entry.timeRange) })
        guard !touched.isEmpty else { return [] }
        return CreditsKind.allCases.flatMap { project.creditsSequences($0, forAsset: clip.id) }.filter { touched.contains($0.id) }
    }

    private func markCredits(_ kind: CreditsKind, sequence: UUID?, on target: MediaPiece?) {
        guard let target else { return NSSound.beep() }
        let marked = sequence ?? UUID(), snapshot = drawnSnapshot
        let range = CMTimeRange(start: target.start, end: target.end)
        if let clip = project.mediaClip(id: target.assetID) {
            if clip.creditsTouch(marked, range) {
                project.extendCredits(marked, with: target, scenes: snapshot.scenes(of:))
            } else {
                let onCuts = clip.onCuts(range, of: snapshot.scenes(of: clip.id))
                project.markCredits(kind, on: MediaPiece(assetID: clip.id, start: onCuts.start, end: onCuts.end), sequence: marked)
            }
        }
        if sequence == nil { lookForNewCredits(marked, from: target.assetID) }
        // What was picked is listed elsewhere now, or hidden.
        interaction.picked.clear()
        interaction.picked.forgetRanges { $0.assetID == target.assetID }
    }

    private func excludeCredits(_ entry: BrowserEntry, _ target: MediaPiece?) {
        guard let sequence = entry.credits, let target else { return NSSound.beep() }
        project.excludeCredits(target, from: sequence)
        // It is listed with its episode's scenes now.
        interaction.picked.clear()
        interaction.picked.forgetRanges { $0.assetID == target.assetID }
    }

    /// Looks for a sequence just begun in the series' other episodes, and
    /// asks about those that have it. Says nothing when none does.
    private func lookForNewCredits(_ sequence: UUID, from asset: UUID) {
        creditsSearching?.cancel()
        guard let search = project.creditsSearch(for: sequence, fromAsset: asset, analysis: analysis), search.isLongEnough else { return }
        creditsSearching = Task {
            guard let findings = try? await search.run(), !Task.isCancelled, findings.results.contains(where: { $0.match != nil }),
                  // Not undone, moved or marked elsewhere meanwhile.
                  project.mediaClip(id: search.source)?.credits.contains(where: { $0.sequence == sequence && $0.range == search.range }) == true
            else { return }
            creditsFinder = CreditsFinderTarget(search: search, findings: findings)
        }
    }

    private func findCredits(_ block: CreditsBlock) {
        creditsSearching?.cancel()
        guard let search = project.creditsSearch(for: block.sequence.id, fromAsset: block.source.id, analysis: analysis) else {
            RefusalNotice.shared.tell("Every video of this series has this \(block.sequence.kind.name.lowercased()) marked.")
            return
        }
        creditsFinder = CreditsFinderTarget(search: search)
    }

    /// A series' name, or a season of it, over its files, or Openings or
    /// Endings over the series' own, with a triangle that hides them, as a
    /// double-click does. A click picks every file under it, ready for the
    /// info editor, keywords or a timeline; its name is in the selection's
    /// color while they all are.
    private func groupHeading(
        _ group: ClipsTabModel.GroupHeading, picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot
    ) -> some View {
        let credits: CreditsKind? = if case .credits(let kind) = group.level { kind } else { nil }
        let count = credits == nil ? group.assetIDs.count : group.credits.count
        let unit = credits?.name.lowercased() ?? "file"
        let countText = count == 1 ? "1 \(unit)" : "\(count) \(unit)s"
        let held = credits == nil ? "Files" : "Scenes"
        let isSeries = group.level == .series
        let series = group.credits.first?.source.info.series ?? snapshot.clips.first { $0.id == group.assetIDs.first }?.info.series
        let named = isSeries ? group.title : "\(group.title) of \(series ?? "")"
        let line = LineID.group(group.key)
        let isOpen = !collapsed.contains(line)
        let isSelected = ClipsTabModel.isWhollyPicked(under: line, snapshot: snapshot, picked: picked)
        let pick = { (flags: NSEvent.ModifierFlags) in interaction.pick(line, flags: flags, snapshot: drawnSnapshot) }
        let toggle = { collapsed.set(line, open: collapsed.contains(line)) }
        let editFiles = {
            if count > 1 { editInfo(ofAssets: group.assetIDs) } else if let id = group.assetIDs.first { editInfo(of: id) }
        }
        return HStack(alignment: .firstTextBaseline, spacing: ClipsTabModel.chevronGap) {
            DisclosureChevron(
                isExpanded: isOpen, label: credits == nil ? "Files of \(named)" : named,
                help: (isOpen ? "Hide " : "Show ") + (credits == nil ? "the files of \(named)" : named)
                    + (isSeries ? "; with Option, of every series" : "; with Option, all seasons, openings and endings"),
                toggleAll: { toggleAll(like: line) }, action: toggle
            )
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .onHover { rowActions.isOverRowButton = $0 }
            // Series, season, then file, each a size down. Openings and
            // endings are the seasons' size, but marked and dimmer, so they
            // don't read as one more season.
            HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
                if credits != nil {
                    Image(systemName: "music.note").font(Design.Typeface.glyphSmall).decorative()
                }
                Text(group.title)
                    .font(isSeries ? Design.Typeface.seriesTitle : Design.Typeface.seasonTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(credits == nil ? Design.textPrimary : Design.textSecondary)
            .fileNameBox(isSelected: isSelected)
            Text(countText)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.textTertiary)
                .fixedSize()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // On the press, with the keys held, as a video's name takes it.
        .onMouseDown(outset: ClipTitleRow.clickOutset) { clicks in
            clipPress.claim()
            focused = true
            guard !rowActions.isOverRowButton else { return }
            pick(ClickKeys.current)
            if clicks == 2, ClickKeys.current.isEmpty { toggle() }
        }
        .help("Select the \(countText) in \(named)")
        .contextMenu {
            Button("Select \(countText.capitalized)") { pick([]) }
            Button(isOpen ? "Hide \(held)" : "Show \(held)", action: toggle)
            Button((isOpen ? "Hide" : "Show") + (isSeries ? " Files of All Series" : " All Seasons, Openings and Endings")) {
                toggleAll(like: line)
            }
            if credits == nil {
                Divider()
                Button(count > 1 ? "Edit Info of \(countText.capitalized)…" : "Edit Info…", action: editFiles)
                Button("Read Episodes from Names") { readEpisodes(fromNamesOf: group.assetIDs) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(named), \(countText)")
        .accessibilityValue(isOpen ? "shown" : "hidden")
        .accessibilityAddTraits(isSelected ? [.isHeader, .isButton, .isSelected] : [.isHeader, .isButton])
        .accessibilityHint("Selects its \(held.lowercased())")
        .accessibilityAction { pick([]) }
        .accessibilityAction(named: isOpen ? "Hide \(held)" : "Show \(held)", toggle)
        .accessibilityActions { if credits == nil { Button("Edit Info", action: editFiles) } }
    }

    /// A click on a video's name: picks every scene of it listed, as
    /// `BrowserSelection.clickAll` takes the keys held.
    private func pickWhole(_ assetID: UUID, flags: NSEvent.ModifierFlags) {
        interaction.pick(.heading(assetID), flags: flags, snapshot: drawnSnapshot)
    }

    /// Shows or hides the scenes under a video's heading, or an opening's
    /// or ending's (`id` its sequence).
    private func toggleScenes(of id: UUID) {
        if collapsed.ids.contains(id) { collapsed.ids.remove(id) } else { collapsed.ids.insert(id) }
    }

    /// Opens or closes every heading of the level of `heading`, whichever
    /// it is about to become itself.
    private func toggleAll(like heading: LineID) {
        let opens = collapsed.contains(heading)
        for other in ClipsTabModel.headings(like: heading, snapshot: drawnSnapshot) { collapsed.set(other, open: opens) }
    }

    // MARK: - Strips

    /// Clips side by side, each its title over its one thumbnail, the
    /// title cut short to the thumbnail's width; a scene, its thumbnail
    /// under its number. The row's spacing is inside each clip, so the
    /// rules between them run the row's height down to its shelf.
    private func gridRow(_ cells: [ClipsTabModel.GridCell], picked: BrowserSelection<BrowserItemID>, snapshot: Snapshot) -> some View {
        HStack(alignment: .top, spacing: ClipsTabModel.gridSpacing) {
            ForEach(cells, id: \.entry.id) { cell in
                VStack(alignment: .leading, spacing: Design.Space.tight) {
                    if cell.entry.sceneNumber != nil {
                        badgedStrip(cell.entry, layout: cell.layout, used: cell.used, picked: picked, snapshot: snapshot)
                    } else {
                        title(cell.entry, isUsed: cell.isUsed, picked: picked, snapshot: snapshot)
                            .lineLimit(1)
                            .frame(width: cell.columnWidth, alignment: .leading)
                        stripRow(cell.entry, layout: cell.layout, row: 0, used: cell.used, picked: picked, snapshot: snapshot)
                            .pointedOut(cell.entry.id)
                    }
                }
                .frame(width: cell.columnWidth, alignment: .leading)
                .padding(.top, Design.Space.step)
                .padding(.bottom, ClipsTabModel.gridSpacing - Design.Space.step)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .browserCellRules(at: ClipsTabModel.rulePositions(of: cells))
    }

    /// A scene's first strip row with its number over its top left corner.
    /// The number is the scene's title, so what VoiceOver reads of the
    /// scene, as an asset's name is; the strip under it stays hidden.
    private func badgedStrip(
        _ entry: BrowserEntry, layout: FilmstripLayout, used: [SecondsSpan], picked: BrowserSelection<BrowserItemID>,
        snapshot: Snapshot
    ) -> some View {
        stripRow(entry, layout: layout, row: 0, used: used, picked: picked, snapshot: snapshot)
            .overlay(alignment: .topLeading) {
                title(entry, isUsed: !used.isEmpty, picked: picked, snapshot: snapshot)
            }
            .pointedOut(entry.id)
    }

    private func stripRow(
        _ entry: BrowserEntry, layout: FilmstripLayout, row: Int, used: [SecondsSpan], picked: BrowserSelection<BrowserItemID>,
        snapshot: Snapshot
    ) -> some View {
        let part = ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot)
        return ClipStripRow(
            entry: entry, layout: layout, row: row,
            isSelected: picked.contains(entry.id) && part == nil,
            range: part?.span, handles: part?.span ?? picked.handled(entry.id, duration: layout.duration), runsOn: part?.runsOn ?? [],
            used: used,
            detection: row == 0 && entry.id == .asset(entry.clip.id) ? analysis : nil,
            skim: skim, isKeywordTarget: isKeywordDropTarget(entry.id), actions: rowActions
        )
        .equatable()
        .contextMenu { DeferredMenu { menu(for: entry, snapshot: snapshot) } }
        // The title line is the clip for VoiceOver; the pictures add nothing.
        .accessibilityHidden(true)
    }

    /// What a drag from `point` carries (see
    /// `ClipsTabInteraction.draggedPieces`), with its picture.
    private func dragText(
        _ entry: BrowserEntry, layout: FilmstripLayout, at point: CGPoint, flags: NSEvent.ModifierFlags
    ) -> (text: String, image: NSImage)? {
        // Dragged to the timeline, the viewer goes back to showing it.
        skim?.end()
        interaction.pickForDrag(entry: entry, layout: layout, at: point, flags: flags, snapshot: drawnSnapshot)
        let pieces = interaction.draggedPieces(entry: entry, layout: layout, at: point, snapshot: drawnSnapshot)
        guard let first = pieces.first, let clip = project.mediaClip(id: first.assetID) else { return nil }
        let image = BrowserDragImage.make(
            picture: Self.dragPicture(of: clip, at: first.start, height: layout.cellSize.height), symbol: "waveform",
            tone: NSColor(Design.ClipTone.of(.media(clip), streams: .videoAndAudio).color), size: layout.cellSize, count: pieces.count
        )
        return (MediaDragPayload.beginDrag(pieces).text, image)
    }

    /// The clip's picture nearest `start` already made (a range seldom
    /// starts where a thumbnail does); nil for sound, or none made yet.
    private static func dragPicture(of clip: MediaClip, at start: CMTime, height: CGFloat) -> NSImage? {
        guard clip.kind.hasPictures, let url = clip.url else { return nil }
        return FrameThumbnails.nearestCached(url: url, time: clip.fileTime(forSourceTime: start), height: height)
    }

    // MARK: - Skimming

    private func skimTarget(_ entry: BrowserEntry) -> BrowserSkim.Target {
        BrowserSkim.Target(item: entry.id, clip: entry.clip, start: entry.start, duration: entry.duration)
    }

    /// Shows `entry` at `seconds` into it in the viewer, on its nearest
    /// frame. Played from there, a scene goes on into the scenes after it,
    /// to the end of its file, and backward through those before it.
    private func skim(_ entry: BrowserEntry, at seconds: Double) {
        skim?.skim(skimTarget(entry), at: entry.snapped(seconds), followers: { target in
            ClipsTabModel.entries(after: target.item.base as? BrowserItemID, snapshot: drawnSnapshot).map(skimTarget)
        }, leaders: { target in
            ClipsTabModel.entries(before: target.item.base as? BrowserItemID, snapshot: drawnSnapshot).map(skimTarget)
        })
    }

    /// The line showing where a clip is being played; nil while none is.
    private func playingLine(_ skim: BrowserSkim) -> LineID? {
        guard skim.isPlaying, let item = skim.target?.item.base as? BrowserItemID else { return nil }
        return ClipsTabModel.lineID(of: item, at: skim.seconds, in: memos.lines.latest ?? [])
    }

    /// What the keys read of the viewer's skimming.
    private var skimState: ClipsTabInteraction.Skim {
        guard let skim else { return .none }
        // I and O pressed while it plays mark the frame on screen.
        skim.catchUp()
        // A still has no time for I and O to mark.
        let item = skim.target?.isStill == true ? nil : skim.target?.item.base as? BrowserItemID
        return ClipsTabInteraction.Skim(item: item, seconds: skim.seconds, isActive: skim.isActive)
    }

    /// What skimming a shape or pattern after the footage shows.
    private func objectSkimTarget(_ object: PickedObject) -> BrowserSkim.Target? {
        switch object {
        case .shape(let id):
            project.placedShapes(activeIn: activeTimelineID).first { $0.id == id }.flatMap { nestedPreviews?.skimTarget(of: $0) }
        case .pattern(let id):
            project.timeline(id: id).flatMap { nestedPreviews?.skimTarget(ofPattern: $0) }
        }
    }

    /// Option-Left and Option-Right with a shape or pattern picked: a frame
    /// along it, or ten with Shift, as in a clip.
    private func stepPickedObject(_ press: KeyPress) -> Bool {
        guard let pickedObject, let skim, press.key == .leftArrow || press.key == .rightArrow, press.modifiers.contains(.option),
              let target = objectSkimTarget(pickedObject)
        else { return false }
        if skim.target?.item != target.item { skim.skim(target, at: 0) }
        skim.step(frames: (press.modifiers.contains(.shift) ? 10 : 1) * (press.key == .leftArrow ? -1 : 1))
        return true
    }

    /// Moves `entry`'s skim position by `seconds`, from its start when it
    /// isn't skimmed yet.
    private func skimStep(_ entry: BrowserEntry, seconds: Double) {
        skim(entry, at: (skimState.seconds(in: entry) ?? 0) + seconds)
    }

    // MARK: - Keys

    /// See `ClipsTabInteraction.handleKey`; this carries out what it asks.
    private func handleKey(_ press: KeyPress, snapshot: Snapshot) -> Bool {
        // A name being edited keeps its keys: Delete, Return, the arrows
        // and I and O are the field's, not the list's (as in the
        // Timelines tab).
        // So do the popovers over the list, and any field typed in:
        // SwiftUI hands this handler the presses of a popover's fields
        // too, and E in the info editor's put the clip in the timeline.
        // The list keeps the focus while another panel is worked in, whose
        // the keys are then.
        guard ActivePanel.hasKeys(.browser, activePanel), renamingAsset == nil, infoAsset == nil, keywordTargets == nil,
              !(NSApp.keyWindow?.firstResponder is NSText)
        else { return false }
        if stepPickedObject(press) { return true }
        if press.key == "k" {
            guard press.modifiers == .command else { return false }
            editKeywords(ClipsTabModel.keywordTargets(picked: interaction.picked, snapshot: snapshot))
            return true
        }
        // The arrows move through the rows on screen.
        let lines = memos.lines.latest ?? self.lines(snapshot)
        let isArrow = [.upArrow, .downArrow, .leftArrow, .rightArrow].contains(press.key)
        let outcome = interaction.handleKey(
            press.key, modifiers: press.modifiers, snapshot: snapshot, rows: isArrow ? ClipsTabModel.stopRows(of: lines) : [], skim: skimState
        )
        guard case .handled(let effects) = outcome else { return false }
        for effect in effects {
            switch effect {
            case .skim(let entry, let seconds): skim(entry, at: seconds)
            case .step(let frames): skim?.step(frames: frames)
            case .endSkim: skim?.end()
            case .addToTimeline(let pieces, let item): addToTimeline(pieces, from: item)
            case .rename(let assetID): renamingAsset = assetID
            case .removeSelection: if !removeSelection(snapshot) { refuseRemovingScenes() }
            case .show(let stop, let down): pendingKeyScroll = ClipsTabModel.lineID(of: stop, goingDown: down, room: height, in: lines)
            case .setOpen(let heading, let open): collapsed.set(heading, open: open)
            }
        }
        return true
    }

    // MARK: - Menus

    @ViewBuilder
    private func menu(for entry: BrowserEntry, snapshot: Snapshot) -> some View {
        let picked = interaction.picked
        let ids = picked.dragged(from: entry.id, in: snapshot.order)
        let hasRange = ClipsTabModel.rangePart(of: entry, picked: picked, snapshot: snapshot) != nil
        Button(hasRange ? "Add Range to Timeline" : ids.count > 1 ? "Add \(ids.count) Clips to Timeline" : "Add to Timeline") {
            addToTimeline(ClipsTabModel.piecesToAdd(from: entry.id, snapshot: snapshot, picked: interaction.picked), from: entry.id)
        }
        Button(hasRange ? "Add Range to Clip Bin" : ids.count > 1 ? "Add \(ids.count) Clips to Clip Bin" : "Add to Clip Bin") {
            addToClipBin(ClipsTabModel.piecesToAdd(from: entry.id, snapshot: snapshot, picked: interaction.picked))
        }
        findAllButton(ids.compactMap { snapshot.byID[$0] }.map(findQuery(for:)))
        keywordMenu(ClipsTabModel.keywordTargets(from: entry.id, picked: picked, snapshot: snapshot))
        frameRateMenu(entry.clip)
        creditsMenu(entry, snapshot: snapshot)
        if ids.count == 1 {
            switch entry.id {
            case .asset:
                assetMenu(entry.clip)
            case .scene(let assetID, _):
                sceneMenu(entry, assetID: assetID, scenes: snapshot.scenes(of: assetID))
            }
        } else {
            let sceneIDs = ClipsTabModel.sceneIDs(ids, of: entry.clip.id)
            let scenes = snapshot.scenes(of: entry.clip.id)
            if sceneIDs.count == ids.count {
                Divider()
                Button("Split Scenes…") { splitter?.show(ClipsTabModel.splitterFocus(for: ids, snapshot: snapshot), selecting: sceneIDs) }
                if !ClipsTabModel.cutsToRemove(Set(sceneIDs), in: scenes).isEmpty {
                    Button("Merge Selected Scenes") { mergeScenes(Set(sceneIDs), assetID: entry.clip.id, scenes: scenes) }
                }
            }
            let infoAssets = ClipsTabModel.assetsForInfo(from: entry.id, picked: picked, snapshot: snapshot)
            if infoAssets.count > 1 {
                Divider()
                Button("Edit Info of \(infoAssets.count) Files…") { editInfo(ofAssets: infoAssets) }
                Button("Read Episodes from Names") { readEpisodes(fromNamesOf: infoAssets) }
            }
            let assets = picked.contains(entry.id) ? ClipsTabModel.wholeAssetsPicked(snapshot: snapshot, picked: picked) : []
            if !assets.isEmpty {
                Divider()
                Button(assets.count > 1 ? "Remove \(assets.count) Clips from Project" : "Remove from Project") {
                    removeFromProject(assets)
                }
            }
        }
    }

    /// The menu bar's, of the first clip picked and those picked with it.
    private func menuBarMenu(_ snapshot: Snapshot) -> AssetMenu {
        let first = interaction.picked.ordered(in: snapshot.order).first.flatMap { snapshot.byID[$0] }
        return AssetMenu(
            // The clips used count, for whether Find All has anything to find.
            state: [
                AnyHashable(first?.id), AnyHashable(interaction.picked.revision), AnyHashable(memos.filtered.revision),
                AnyHashable(memos.used.revision), AnyHashable(activeTimelineID),
            ],
            items: first.map { entry in { AnyView(menu(for: entry, snapshot: snapshot)) } }
        )
    }

    @ViewBuilder
    private func assetMenu(_ clip: MediaClip) -> some View {
        Button("Rename") { renamingAsset = clip.id }
        if clip.kind != .video { Button("Duplicate") { duplicate(clip) } }
        Button("Edit Info…") { editInfo(of: clip.id) }
        Button("Read Episode from Name") { readEpisodes(fromNamesOf: [clip.id]) }
            .disabled(MediaInfo.detected(fromName: clip.name) == nil)
        if clip.kind == .video {
            Divider()
            Button("Split Scenes…") { splitScenes(of: clip) }
            if clip.skipsSceneDetection {
                Button("Detect Scenes") { project.setDetectsScenes(true, ofAsset: clip.id) }
            } else {
                Button("Cut Sensitivity…") {
                    sensitivityTarget = SensitivityTarget(assetID: clip.id)
                }
                .disabled(analysis.tracks[clip.id] == nil)
                AnalysisIdleButton(title: "Find Scenes Again", analysis: analysis, assetID: clip.id) {
                    analysis.reanalyze(clip, in: project)
                }
                // Stops a search under way, too; undoable, as any edit.
                Button("Don't Detect Scenes") { project.setDetectsScenes(false, ofAsset: clip.id) }
            }
        }
        if clip.kind == .audio, clip.url != nil, let beatMatch {
            Divider()
            Button("Beat Match…") { beatMatch.open(assetID: clip.id, in: project) }
        }
        if let problem = analysis.persistenceProblem(for: clip.id) {
            Button(problem.kind == .unreadableProject ? "Retry Reading Results" : "Retry Saving Results") {
                Task { await analysis.retryPersistence() }
            }
        }
        if analysis.firstFailure(for: clip.id) != nil {
            AnalysisIdleButton(title: "Retry Failed Analysis", analysis: analysis, assetID: clip.id) {
                analysis.retryFailures(for: clip.id, in: project)
            }
        }
        Divider()
        if let stillReimport, let title = StillReimport.title(for: clip, clipCount: { project.clipCount(ofAsset: clip.id) }) {
            Button(title) { stillReimport.run(clip.id) }
                .help("Play its frames as a video, in every clip of it")
        }
        ReplaceMediaMenuItems(clip: clip, project: access.binding, analysis: analysis, controller: replacement, packageURL: packageURL)
        Divider()
        // Asks first when the timelines use it.
        Button("Remove from Project") { removeFromProject([clip.id]) }
    }

    /// Change Timeline to the frame rate of `clip`, the one under the
    /// menu, whatever else is picked.
    private func frameRateMenu(_ clip: MediaClip) -> some View {
        FrameRateMenu(clip: clip, project: project, activeTimelineID: activeTimelineID) { project.matchFrameRate($0, to: clip) }
    }

    /// The same for the open timeline, from VoiceOver, which isn't shown
    /// that there is nothing to change.
    private func matchOpenTimeline(to clip: MediaClip) {
        guard project.canMatchFrameRate(activeTimelineID, to: clip) else {
            RefusalNotice.shared.tell("The open timeline is already at \(FrameRateMenu.rateText(clip.frameRate)).")
            return
        }
        project.matchFrameRate(activeTimelineID, to: clip)
    }

    /// Find All for `queries`, disabled when none of them is used, or
    /// where there is no panel to show them.
    private func findAllButton(_ queries: [UsesFinder.Query]) -> some View {
        Button("Find All") { finder?.show(queries) }
            .disabled(finder == nil || queries.allSatisfy { project.uses(of: $0.item, within: $0.range).isEmpty })
    }

    /// Opens Find All on `query`; a note where there is no panel.
    private func findAll(_ query: UsesFinder.Query) {
        if let finder { finder.show([query]) } else { RefusalNotice.shared.tell("Find All works in the project's own window.") }
    }

    /// What Find All looks for from a clip: the whole asset's uses, or a
    /// scene's, those playing some of its stretch of the asset.
    private func findQuery(for entry: BrowserEntry) -> UsesFinder.Query {
        guard let number = entry.sceneNumber else { return findQuery(for: entry.clip) }
        return UsesFinder.Query(
            item: .media(entry.clip.id), range: CMTimeRange(start: entry.start, duration: entry.duration),
            name: "Scene \(number) of \(entry.clip.name)"
        )
    }

    private func findQuery(for clip: MediaClip) -> UsesFinder.Query {
        UsesFinder.Query(item: .media(clip.id), range: nil, name: clip.name)
    }

    @ViewBuilder
    private func sceneMenu(_ entry: BrowserEntry, assetID: UUID, scenes: [SceneRange]) -> some View {
        Divider()
        Button("Split Scenes…") {
            splitter?.show(
                SceneSplitter.Focus(assetID: assetID, start: entry.start, end: CMTimeAdd(entry.start, entry.duration)),
                selecting: ClipsTabModel.sceneIDs([entry.id], of: assetID)
            )
        }
        if case .scene(_, let sceneID) = entry.id {
            Button("Merge with Previous Scene") { mergeScenes([sceneID], assetID: assetID, scenes: scenes) }
                // Only the first scene has no cut before it, and what is
                // left of one after its credits starts at no cut.
                .disabled(scenes.first?.id == sceneID || !scenes.contains { $0.id == sceneID })
        }
    }

    // MARK: - Keywords

    private func filterBar(_ snapshot: Snapshot) -> some View {
        let full = memos.snapshot.latest ?? snapshot
        return KeywordFilterBar(
            filter: filter, names: project.keywordNames,
            shownCount: snapshot.entries.count, totalCount: full.entries.count,
            showsKeywords: $showsKeywords,
            isEditing: Binding(
                get: { keywordTargets != nil },
                set: { open in
                    keywordTargets = open ? ClipsTabModel.keywordTargets(picked: interaction.picked, snapshot: drawnSnapshot) : nil
                }
            ),
            editor: keywordEditor
        )
    }

    /// The keyword list under the filter bar.
    private func keywordShelf(_ snapshot: Snapshot) -> some View {
        let full = memos.snapshot.latest ?? snapshot
        let targets = ClipsTabModel.keywordTargets(picked: interaction.picked, snapshot: snapshot)
        return KeywordShelf(
            names: project.keywordNames, counts: ClipsTabModel.keywordCounts(full), filter: filter,
            canApply: !targets.isEmpty,
            onCreate: { names in
                var edited = project
                for name in names { edited.createKeyword(name) }
                project = edited
            },
            onApply: { name in
                project.addKeyword(name, to: ClipsTabModel.keywordTargets(picked: interaction.picked, snapshot: drawnSnapshot))
            },
            onRename: { name, newName in project.renameKeyword(name, to: newName) },
            onRemoveFromClips: { name in project.removeKeywordFromAllClips(name) },
            onDelete: { name in project.deleteKeyword(name) }
        )
    }

    /// A keyword dropped on a clip's strip: on the range picked in it;
    /// else, when the clip is one of several selected, on all of them;
    /// else on all of the clip (a scene's stretch, for a scene). What the
    /// clip's menu acts on, as Add to Timeline.
    private func dropKeyword(_ name: String, on entry: BrowserEntry) {
        project.addKeyword(name, to: ClipsTabModel.keywordTargets(from: entry.id, picked: interaction.picked, snapshot: drawnSnapshot))
    }

    /// Whether a keyword dragged over the list would go on `id`: the clip
    /// under it, and every clip selected with it.
    private func isKeywordDropTarget(_ id: BrowserItemID) -> Bool {
        guard let target = keywordDropTarget else { return false }
        if target == id { return true }
        let picked = interaction.picked
        guard picked.range != nil else { return picked.contains(target) && picked.contains(id) }
        let covered = ClipsTabModel.rangeEntries(picked: picked, snapshot: drawnSnapshot).map(\.id)
        return covered.contains(target) && covered.contains(id)
    }

    @ViewBuilder
    private func keywordEditor() -> some View {
        if let targets = keywordTargets {
            KeywordEditor(
                subject: keywordSubject(targets), keywords: keywordStates(targets),
                onAdd: { names in
                    // One edit, so one undo, however many were typed.
                    var edited = project
                    for name in names { edited.addKeyword(name, to: targets) }
                    project = edited
                },
                onRemove: { name in project.removeKeyword(name, from: targets) }
            )
        }
    }

    private func keywordMenu(_ targets: [MediaPiece]) -> some View {
        KeywordMenu(
            keywords: keywordStates(targets),
            onSet: { name, on in
                if on { project.addKeyword(name, to: targets) } else { project.removeKeyword(name, from: targets) }
            },
            onEdit: { editKeywords(targets) },
            onRemoveAll: { project.removeAllKeywords(from: targets) }
        )
    }

    /// Every keyword in the project, with how much of `targets` has it.
    private func keywordStates(_ targets: [MediaPiece]) -> [(name: String, coverage: KeywordCoverage)] {
        let project = project
        return project.keywordNames.map { ($0, KeywordCoverage($0, on: targets, in: project)) }
    }

    /// Opens the keyword editor on `targets`, once the menu it may have
    /// been chosen from has gone.
    private func editKeywords(_ targets: [MediaPiece]) {
        guard !targets.isEmpty else {
            RefusalNotice.shared.tell("Select clips, scenes or a range in the browser to give them keywords.")
            return
        }
        DispatchQueue.main.async { keywordTargets = targets }
    }

    /// What the editor's title says the keywords go on.
    private func keywordSubject(_ targets: [MediaPiece]) -> String {
        guard targets.count == 1, let piece = targets.first, let clip = project.mediaClip(id: piece.assetID) else {
            return "\(targets.count) clips"
        }
        let range = CMTimeRange(start: piece.start, end: piece.end)
        if range == clip.wholeRange { return clip.name }
        if let number = drawnSnapshot.entriesByAsset[clip.id]?.first(where: { $0.timeRange == range })?.sceneNumber {
            return "Scene \(number) of \(clip.name)"
        }
        return "part of \(clip.name)"
    }

    /// The files an info button opens its editor on (`assetsForInfo`).
    private func infoClips(for assetID: UUID) -> [MediaClip] {
        let current = project
        return ClipsTabModel.assetsForInfo(ofAsset: assetID, picked: interaction.picked, snapshot: drawnSnapshot)
            .compactMap { current.mediaClip(id: $0) }
    }

    /// Opens the info editor beside the asset's name, once the menu it
    /// may have been chosen from has gone.
    private func editInfo(of assetID: UUID) {
        DispatchQueue.main.async { infoAsset = assetID }
    }

    /// Opens the info editor for several files, once the menu it may
    /// have been chosen from has gone.
    private func editInfo(ofAssets ids: [UUID]) {
        DispatchQueue.main.async { bulkInfo = BulkInfoTarget(assetIDs: ids) }
    }

    /// Reads each file's season and episode, and its series where it has
    /// none, from its name, as one edit; a note when no name has them.
    private func readEpisodes(fromNamesOf ids: [UUID]) {
        var edited = project
        guard edited.detectEpisodes(inAssets: ids) > 0 else {
            RefusalNotice.shared.tell(ids.count == 1
                ? "The name has no season and episode, such as S01E02 or 1x02."
                : "No name has a season and episode, such as S01E02 or 1x02.")
            return
        }
        project = edited
    }

    private func wholePiece(of clip: MediaClip) -> MediaPiece {
        MediaPiece(assetID: clip.id, start: .zero, end: clip.sourceEnd)
    }

    // MARK: - Editing

    /// Adds `pieces` at the playhead (`EditingProject.addAtPlayhead`),
    /// `item`, the one they were added from, flying there.
    private func addToTimeline(_ pieces: [MediaPiece], from item: BrowserItemID?) {
        let time = playhead?.actionTime ?? .zero
        let layerID = project.bottomLayer(for: pieces, in: activeTimelineID)
        let kind = pieces.first.map { project.defaultLayerKind(for: $0) } ?? .video
        BrowserFlight.fly(
            flightPicture(of: pieces), from: item.map(AnyHashable.init), on: motionStage,
            toward: { $0.startPlace?(time, layerID, kind)?.landing }
        ) {
            guard let added = project.addAtPlayhead(pieces, in: activeTimelineID, at: time, mutingSound: mutesAddedSound) else {
                RefusalNotice.shared.tellIfSound(pieces, refusedBy: activeTimelineID, in: project)
                return nil
            }
            selection = TimelineSelection(timelineID: activeTimelineID, layerID: added.layerID, timelineClipID: added.clipID)
            newObjects?.show(layerAddedTo: added.layerID)
            return added.clipID
        }
    }

    /// The thumbnail nearest where the first of `pieces` starts.
    private func flightPicture(of pieces: [MediaPiece]) -> FlightPicture {
        guard let first = pieces.first, let clip = project.mediaClip(id: first.assetID) else { return FlightPicture(tone: Design.accent) }
        let kept = clip.kind.hasPictures ? clip.url.flatMap {
            FrameThumbnails.nearestKept(url: $0, time: clip.fileTime(forSourceTime: first.start))?.image
        } : nil
        return FlightPicture(
            image: kept?.cgImage(forProposedRect: nil, context: nil, hints: nil),
            tone: Design.ClipTone.of(.media(clip), streams: .videoAndAudio).color
        )
    }

    /// Adds all of `clip`, listed by its scenes, from the first of them.
    private func addWhole(_ clip: MediaClip) {
        addToTimeline([wholePiece(of: clip)], from: drawnSnapshot.order.first { drawnSnapshot.byID[$0]?.clip.id == clip.id })
    }

    /// Puts pieces in the clip bin, whether its drawer is open or not.
    private func addToClipBin(_ pieces: [MediaPiece]) {
        ClipBinNotice.stow(pieces, in: project) { project = $0 }
    }

    /// Takes the media wholly selected out of the project; false when no
    /// asset is wholly selected.
    /// Remove with only scenes picked, or none: scenes are parts of their
    /// clip's file, not media of their own.
    private func refuseRemovingScenes() {
        RefusalNotice.shared.tell("A scene is part of its clip and can't be removed alone. Remove the whole clip, or merge scenes in the scene splitter.")
    }

    private func removeSelection(_ snapshot: Snapshot) -> Bool {
        removeFromProject(ClipsTabModel.wholeAssetsPicked(snapshot: snapshot, picked: interaction.picked))
    }

    /// Takes the assets out of the project, undoably; their files stay where
    /// they are. When the timelines use any of them, it asks first, saying
    /// how many uses go with them (`RemovalRequest`). False with none.
    @discardableResult
    private func removeFromProject(_ assetIDs: [UUID]) -> Bool {
        let project = project
        let clips = assetIDs.compactMap { project.mediaClip(id: $0) }
        guard !clips.isEmpty else { return false }
        let ids = clips.map(\.id)
        let used = clips.map { ($0, project.uses(of: .media($0.id))) }.filter { !$0.1.isEmpty }
        guard !used.isEmpty else {
            remove(ids)
            return true
        }
        pendingRemoval = RemovalRequest(
            removing: clips.map(\.name), noun: "clip", action: "Remove",
            uses: used.flatMap(\.1), in: project,
            queries: used.map { findQuery(for: $0.0) }, perform: { remove(ids) }
        )
        return true
    }

    /// Lists the still or sound again, picked and scrolled to.
    private func duplicate(_ clip: MediaClip) {
        guard let made = project.duplicateMedia(clip.id) else { return }
        reveal(MediaPiece(assetID: made, start: .zero, end: clip.sourceEnd))
    }

    private func remove(_ assetIDs: [UUID]) {
        if let skimmed = skim?.target?.item.base as? BrowserItemID, assetIDs.contains(skimmed.assetID) { skim?.end() }
        project.removeMedia(assetIDs)
    }

    // MARK: - Shapes and patterns

    private func shapeActions(add: @escaping (PlacedShape) -> Void) -> ShapeAssetActions {
        ShapeAssetActions(
            addName: "Add a Copy at the Playhead", add: add,
            press: { clipPress.claim() }, pick: { pick(.shape($0.id)) },
            focus: { shape, focused in noteFocus(.shape(shape.id), focused) },
            design: onDesignShape,
            findAll: { findAll(.of($0)) },
            delete: designedPattern == nil ? { delete($0) } : nil
        )
    }

    private var patternActions: PatternAssetActions {
        PatternAssetActions(
            embed: onEmbedPattern,
            rename: { id, name in project.renameTimeline(id, to: name) },
            duplicate: { id in project.duplicateTimeline(id) },
            findAll: { id in
                findAll(UsesFinder.Query(item: .timeline(id), range: nil, name: project.timeline(id: id)?.name ?? ""))
            },
            press: { clipPress.claim() }, pick: { pick(.pattern($0)) },
            focus: { id, focused in noteFocus(.pattern(id), focused) },
            design: designedPattern == nil ? onOpenPattern : nil,
            openInNewWindow: designedPattern == nil ? onOpenPatternInNewWindow : nil,
            delete: designedPattern == nil ? { deletePattern($0) } : nil
        )
    }

    /// Known before the keys go to it, so their leaving the list isn't
    /// taken for leaving the browser.
    private func pick(_ object: PickedObject) {
        interaction.picked.clear()
        pickedObject = object
    }

    /// One lost the keys may be told after another got them.
    private func noteFocus(_ object: PickedObject, _ focused: Bool) {
        if focused { pickedObject = object } else if pickedObject == object { pickedObject = nil }
    }

    /// Deletes a shape, asking first: it is there because a
    /// timeline or pattern has it.
    private func delete(_ shape: PlacedShape) {
        pendingRemoval = RemovalRequest.deleting(shape, in: project) {
            if skim?.target?.item == AnyHashable(ShapeTileID(clipID: shape.clipID)) { skim?.end() }
            project.deleteShapes(shape.family)
        }
    }

    /// Deletes a pattern, asking first when timelines or patterns use it.
    private func deletePattern(_ id: UUID) {
        guard project.canDeleteTimeline(id) else { return }
        let perform = {
            if skim?.target?.item == AnyHashable(TimelineStripID(timelineID: id)) { skim?.end() }
            project.deleteTimelines([id])
        }
        if let request = RemovalRequest.deleting(timelines: [id], noun: "pattern", in: project, perform: perform) {
            pendingRemoval = request
        } else {
            perform()
        }
    }

    private func mergeScenes(_ sceneIDs: Set<String>, assetID: UUID, scenes: [SceneRange]) {
        let cuts = ClipsTabModel.cutsToRemove(sceneIDs, in: scenes)
        project.editScenesFollowingClips(ofAsset: assetID, track: analysis.tracks[assetID]) { edits in
            for cut in cuts { edits.removeCut(cut) }
        }
        interaction.picked.clear()
    }
}

/// A row of clips side by side, drawn again only when what it shows, or
/// what its titles, menus and VoiceOver say, changes (`GridRowInputs`): an
/// edit to the timelines otherwise drew every row in view again, each clip
/// with its menus and actions, though at most one clip's red line moved.
private struct BrowserGridRow<Content: View>: View, Equatable {
    let inputs: ClipsTabModel.GridRowInputs
    let content: () -> Content

    nonisolated static func == (lhs: BrowserGridRow, rhs: BrowserGridRow) -> Bool {
        MainActor.assumeIsolated { lhs.inputs == rhs.inputs }
    }

    var body: some View { content() }
}

/// Keeps the line being played in view, scrolling no further than that
/// takes. A view of its own, reading the skim position, so only it redraws
/// as the clip plays.
private struct PlayFollower: View {
    let line: () -> ClipsTabModel.LineID?
    let scroll: (ClipsTabModel.LineID) -> Void

    var body: some View {
        Color.clear.onChange(of: line()) { _, line in
            if let line { scroll(line) }
        }
    }
}

private extension View {
    /// The line's rule, run out across the list's side padding to the
    /// well's edges.
    @ViewBuilder
    func ruled(_ rule: ClipsTabModel.Rule?) -> some View {
        switch rule {
        case .above: browserShelf(.top, bleed: ClipsTab.sidePadding)
        case .below: browserShelf(.bottom, bleed: ClipsTab.sidePadding)
        case nil: self
        }
    }

    /// A file's name at the head of what is under it, which stays at the
    /// top of the list.
    func pinnedLabel() -> some View { modifier(PinnedLabel()) }
}

/// Covers what scrolls under a file's name while it is kept at the top of
/// the list; in its place among the lines, it is drawn as any of them.
private struct PinnedLabel: ViewModifier {
    @State private var isKept = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isKept {
                    Design.Surface.raised.color
                        .browserShelf(.bottom)
                        .padding(.horizontal, -ClipsTab.sidePadding)
                }
            }
            // At the top of the view, and not because the list is.
            .onGeometryChange(for: Bool.self) {
                $0.frame(in: .scrollView).minY < 0.5 && $0.frame(in: .named(ClipsTabPlace.space)).minY > 0.5
            } action: { isKept = $0 }
    }
}
