import AppKit
import CoreMedia
import SwiftUI

/// How the browser's Timelines tab is laid out, chosen in its view options.
enum TimelinesLayout: String, CaseIterable, Identifiable {
    /// Each timeline a filmstrip of its frames, skimmed as clips are
    /// (`TimelineFilmstrips`).
    case filmstrips
    /// The tree of what embeds what, each timeline a row with its icon,
    /// name, duration and settings, and no pictures.
    case tree

    var id: Self { self }

    var title: String {
        switch self {
        case .filmstrips: "Filmstrips"
        case .tree: "Tree"
        }
    }
}

/// The browser's Timelines tab, laid out as filmstrips
/// (`TimelineFilmstrips`) or as the tree below, as its view options say.
///
/// The tree: the project's timelines, each nested under the timeline it is
/// embedded in (with a disclosure triangle), the main timeline first, with
/// its duration and settings. Selecting works as in the Assets tab in both:
/// a click selects one, Command-click adds or takes one out, Shift-click
/// selects a run, and the arrows move the selection. A double-click opens
/// one in the editor, and a click on the name of the only one selected,
/// or Return, renames it. Its menu embeds the selected timelines (or the
/// picked range of one) in the active timeline or duplicates them, and
/// renames or opens the one clicked; it and Delete delete those nothing
/// uses. Dragged, the selected timelines go
/// onto the timeline embedded, as clips do, or onto an effect that takes
/// an input. The active timeline is marked as open.
struct TimelinesList: View {
    let project: EditingProject
    let activeTimelineID: UUID
    let onOpen: (UUID) -> Void
    /// Embeds timelines in the active timeline on one layer, back to back,
    /// all of each, or a range of the one timeline.
    let onEmbed: ([UUID], CMTimeRange?) -> Void
    /// Puts pieces (timelines dragged onto another, or chosen from Embed
    /// In) into the timeline given, on one new layer at its top; false
    /// when they can't go.
    var onEmbedInto: (MediaDragPayload, UUID) -> Bool = { _, _ in false }
    let onDuplicate: (UUID) -> Void
    var onRename: (UUID, String) -> Void = { _, _ in }
    /// Opens a timeline in a window of its own; nil where there is none.
    var onOpenInNewWindow: ((UUID) -> Void)?
    /// Deletes timelines with their uses; only ones `canDeleteTimeline`
    /// allows are passed.
    var onDelete: ([UUID]) -> Void = { _ in }

    @AppStorage(Preferences.browserSort) private var sort = BrowserSort.added
    @AppStorage(Preferences.timelinesLayout) private var layout = TimelinesLayout.filmstrips
    @State private var picked = BrowserSelection<UUID>()
    /// The timeline whose name is being edited in its row.
    @State private var renamingID: UUID?
    /// A press on a row, which the tree's own click leaves alone.
    @State private var rowPress = PressClaim()
    @FocusState private var focused: Bool
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    /// The list keeps the focus while another panel is worked in, whose the
    /// keys are then.
    private var hasKeys: Bool { ActivePanel.hasKeys(.browser, activePanel) }
    @Environment(BrowserSkim.self) private var skim: BrowserSkim?
    /// Find All's panel; absent where there is no editor (previews, tests).
    @Environment(UsesFinder.self) private var finder: UsesFinder?
    @Environment(TimelineNaming.self) private var naming: TimelineNaming?
    /// Deleting timelines others use, waiting to be agreed to.
    @State private var pendingRemoval: RemovalRequest?
    /// The parts of timelines a drag that they take is over.
    @State private var dropHovered: Set<TimelineDropPart> = []

    /// A timeline at its place in the tree.
    struct Node: Identifiable {
        var id: UUID { timelineID }
        let timelineID: UUID
        let children: [Node]?
    }

    /// The tree, each timeline once: under the timeline nearest the top
    /// that embeds it (the first of those, in order), so one embedded in two
    /// timelines isn't listed twice. Sorted by name, each level is in
    /// name order, the main timeline still first. Patterns are among the
    /// assets (`PatternAssets`), not here; a timeline only a pattern embeds
    /// is at the top.
    nonisolated static func nodes(of project: EditingProject, sort: BrowserSort = .added) -> [Node] {
        // Breadth first, so a timeline goes to its shallowest parent;
        // claiming each once also stops a cycle a damaged file could hold.
        let listed = project.timelines.filter { !$0.isPattern }.map(\.id)
        let embedded = Set(listed.flatMap(project.embeddedTimelines(in:)))
        let roots = listed.filter { $0 == project.rootTimelineID || !embedded.contains($0) }
        let main = roots.filter { $0 == project.rootTimelineID }
        let top = main + sort.ordered(roots.filter { $0 != project.rootTimelineID }, in: project)
        var claimed = Set(top + project.timelines.filter(\.isPattern).map(\.id))
        var children: [UUID: [UUID]] = [:]
        var queue = top[...]
        while let parent = queue.popFirst() {
            for child in project.embeddedTimelines(in: parent) where !claimed.contains(child) {
                claimed.insert(child)
                children[parent, default: []].append(child)
                queue.append(child)
            }
        }
        func node(_ timelineID: UUID) -> Node {
            let below = sort.ordered(children[timelineID] ?? [], in: project).map(node)
            return Node(timelineID: timelineID, children: below.isEmpty ? nil : below)
        }
        return top.map(node)
    }

    /// A timeline as listed: where it is in the tree.
    struct Row: Identifiable, Equatable {
        var id: UUID { timelineID }
        let timelineID: UUID
        let depth: Int
        let hasChildren: Bool
    }

    /// The tree as the rows it shows, top to bottom, leaving out what is
    /// under a collapsed row. It is drawn as one flat list with triangles
    /// of our own: rows in a `DisclosureGroup` are an outline view's, which
    /// takes clicks on them for itself, so double-clicking a timeline that
    /// embeds others, or is embedded, often didn't open it.
    nonisolated static func rows(of nodes: [Node], collapsed: Set<UUID>) -> [Row] {
        var rows: [Row] = []
        func add(_ node: Node, depth: Int) {
            rows.append(Row(timelineID: node.timelineID, depth: depth, hasChildren: node.children != nil))
            guard !collapsed.contains(node.timelineID) else { return }
            for child in node.children ?? [] { add(child, depth: depth + 1) }
        }
        for node in nodes { add(node, depth: 0) }
        return rows
    }

    /// Rows whose nested timelines are hidden. All start shown, since the
    /// nesting is what the tab is for, until the person hides some: those
    /// are kept in the window's view memory, so they stay hidden.
    @State private var collapsed: Set<UUID> = []
    /// The timeline the arrow keys move from in the tree: the last clicked
    /// or stepped to, which with Shift isn't the one the run starts at.
    @State private var cursor: UUID?
    /// The one the arrow keys went to, to scroll to; nil once there.
    @State private var pendingScroll: UUID?
    /// Where the window keeps the hidden rows and the range last picked of
    /// each timeline, so they outlast the tab; absent where nothing is kept
    /// (previews, tests).
    @Environment(\.timelineViewMemory) private var viewMemory

    var body: some View {
        let nodes = Self.nodes(of: project, sort: sort)
        // Every timeline, in the tree's order read top to bottom.
        let all = Self.rows(of: nodes, collapsed: []).map(\.timelineID)
        Group {
            switch layout {
            case .tree:
                tree(Self.rows(of: nodes, collapsed: collapsed))
            case .filmstrips:
                TimelineFilmstrips(
                    project: project, activeTimelineID: activeTimelineID, order: all,
                    picked: $picked, renamingID: $renamingID, dropHovered: $dropHovered,
                    onOpen: open, onRename: onRename, onEmbedInto: onEmbedInto,
                    onEmbed: embedOrRefuse, onDuplicate: onDuplicate, onDelete: deleteOrRefuse, onFindAll: findAll,
                    revealing: $pendingScroll,
                    menu: { id in AnyView(Menu(list: self, id: id, order: all)) }
                )
                .onChange(of: all) { _, order in picked.keep(only: order) }
            }
        }
        // Timelines deleted, or made shorter, since their ranges were picked.
        .onChange(of: project.timelines.map(\.duration)) { _, _ in keepRanges() }
        // What was left hidden and picked in this project: as the tab
        // opens, and as the window's project opens, which reads them from
        // its package.
        .onChange(of: project.id, initial: true) { _, _ in
            collapsed = viewMemory?.browser.collapsedTimelines ?? []
            picked.remember(viewMemory?.browser.timelineRanges ?? [:])
            keepRanges()
        }
        // Clips were just put in it: the list may only now be showing.
        .onChange(of: naming?.toName, initial: true) { _, made in
            guard let made else { return }
            naming?.toName = nil
            name(made)
        }
        .onChange(of: collapsed) { _, collapsed in
            viewMemory?.updateBrowser { $0.collapsedTimelines = collapsed }
        }
        .onChange(of: picked.revision) { _, _ in
            let spans = picked.rangeSpans
            viewMemory?.updateBrowser { $0.timelineRanges = spans }
        }
        // In either layout, from the keys or the Edit menu while the
        // browser is the active panel (see `EditCommands`).
        .onKeyPress(keys: [.delete, .deleteForward]) { press in
            guard hasKeys, renamingID == nil, press.modifiers.isDisjoint(with: [.control, .option, .shift]), !picked.items.isEmpty else {
                return .ignored
            }
            if !deleteSelection(order: all) { refuseDeletingMain() }
            return .handled
        }
        .focusedSceneValueUnlessDrafting(\.browserEditActions, EditMenuActions(
            delete: { if !deleteSelection(order: all) { refuseDeletingMain() } },
            // What is shown: a collapsed row's timelines stay out.
            selectAll: { picked.selectAll(in: layout == .tree ? Self.rows(of: nodes, collapsed: collapsed).map(\.timelineID) : all) },
            state: [AnyHashable(picked.revision), AnyHashable(all), AnyHashable(collapsed), AnyHashable(layout)]
        ))
        .removalConfirmation($pendingRemoval, finder: finder)
    }

    /// Picks a timeline, shows it and starts editing its name.
    private func name(_ id: UUID) {
        guard project.timeline(id: id) != nil else { return }
        // Whatever it is nested in has to be open for its row to show.
        let rows = Self.rows(of: Self.nodes(of: project, sort: sort), collapsed: [])
        if let index = rows.firstIndex(where: { $0.timelineID == id }) {
            var depth = rows[index].depth
            for row in rows[..<index].reversed() where row.depth < depth {
                collapsed.remove(row.timelineID)
                depth = row.depth
            }
        }
        picked.click(id, restoring: layout == .filmstrips)
        cursor = id
        // On the next turn, for a list that has only now appeared: in one
        // not in the window yet, the field wouldn't get the focus.
        Task {
            pendingScroll = id
            renamingID = id
        }
    }

    /// Deletes the selected timelines; false when only the main one is.
    private func deleteSelection(order: [UUID]) -> Bool {
        delete(picked.ordered(in: order))
    }

    /// Deletes those of `ids` that can go (all but the main timeline), with
    /// the clips embedding them; false when none can. When other timelines
    /// use them, it asks first, saying how many uses go with them.
    @discardableResult
    private func delete(_ ids: [UUID]) -> Bool {
        let deletable = ids.filter(project.canDeleteTimeline)
        guard !deletable.isEmpty else { return false }
        let perform = {
            if let skimmed = skim?.target?.item.base as? TimelineStripID, deletable.contains(skimmed.timelineID) { skim?.end() }
            renamingID = nil
            onDelete(deletable)
        }
        if let request = RemovalRequest.deleting(timelines: deletable, noun: "timeline", in: project, perform: perform) {
            pendingRemoval = request
        } else {
            perform()
        }
        return true
    }

    /// What Find All looks for from a timeline: the clips embedding it and
    /// the effects taking it as an input.
    private func findQuery(for id: UUID) -> UsesFinder.Query? {
        project.timeline(id: id).map { UsesFinder.Query(item: .timeline(id), range: nil, name: $0.name) }
    }

    /// Opens Find All on one timeline; a note where there is no panel.
    private func findAll(_ id: UUID) {
        guard let finder, let query = findQuery(for: id) else {
            return RefusalNotice.shared.tell("Find All works in the project's own window.")
        }
        finder.show([query])
    }

    private func tree(_ rows: [Row]) -> some View {
        let order = rows.map(\.timelineID)
        return ScrollViewReader { scroller in
            treeList(rows, order: order)
                // No further than it takes to show the timeline stepped to.
                .onChange(of: pendingScroll) { _, id in
                    guard let id else { return }
                    scroller.scrollTo(id)
                    pendingScroll = nil
                }
        }
    }

    private func treeList(_ rows: [Row], order: [UUID]) -> some View {
        List {
            ForEach(rows) { listed in
                if let timeline = project.timeline(id: listed.timelineID) {
                    row(timeline, listed, order: order)
                }
            }
        }
        .browserListStyle()
        // Clicking off the timelines, below them included, picks nothing,
        // as in the filmstrips and the Assets tab. The tap hears clicks on
        // the rows too, which they have already acted on.
        .contentShape(Rectangle())
        .onTapGesture {
            guard !rowPress.isClaimed else { return }
            focused = true
            picked.clear()
        }
        .focusable()
        .focused($focused)
        .listFocus(of: .browser, $focused)
        .focusEffectDisabled()
        // Return renames the selected timeline, as in the Finder.
        .onKeyPress(.return) {
            guard hasKeys, renamingID == nil, picked.items.count == 1, let id = picked.items.first else { return .ignored }
            renamingID = id
            return .handled
        }
        // Up and Down move the selection, Shift extends it, as in the
        // Assets tab; Right and Left show and hide what the selected
        // timeline embeds, and go in to the first of them and out to the
        // one it is under, as in the Finder's list view.
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard hasKeys, renamingID == nil else { return .ignored }
            return step(press.key == .upArrow ? -1 : 1, extending: press.modifiers.contains(.shift), in: order)
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard hasKeys, press.modifiers.isDisjoint(with: [.command, .control, .option, .shift]) else { return .ignored }
            return goAcross(press.key == .rightArrow ? .in : .out, rows)
        }
        .onChange(of: order) { _, order in picked.keep(only: order) }
    }

    /// Moves the selection a row up or down from the timeline last clicked
    /// or stepped to, or extends it there with Shift.
    private func step(_ by: Int, extending: Bool, in order: [UUID]) -> KeyPress.Result {
        let from = cursor.flatMap { picked.contains($0) ? $0 : nil } ?? picked.anchor
        guard let next = picked.step(by, from: from, extending: extending, in: order, restoring: false) else { return .ignored }
        cursor = next
        pendingScroll = next
        return .handled
    }

    enum Direction { case `in`, out }

    /// What Right (`in`) and Left (`out`) do on a row of the tree.
    enum AcrossMove: Equatable {
        case open(UUID), close(UUID), go(UUID)
    }

    nonisolated static func across(_ direction: Direction, from id: UUID, rows: [Row], collapsed: Set<UUID>) -> AcrossMove? {
        guard let index = rows.firstIndex(where: { $0.timelineID == id }) else { return nil }
        let row = rows[index]
        let isOpen = row.hasChildren && !collapsed.contains(id)
        switch direction {
        case .in:
            guard row.hasChildren else { return nil }
            return isOpen ? .go(rows[index + 1].timelineID) : .open(id)
        case .out:
            if isOpen { return .close(id) }
            return rows[..<index].last { $0.depth < row.depth }.map { .go($0.timelineID) }
        }
    }

    private func goAcross(_ direction: Direction, _ rows: [Row]) -> KeyPress.Result {
        guard renamingID == nil, picked.items.count == 1, let id = picked.items.first,
              let move = Self.across(direction, from: id, rows: rows, collapsed: collapsed)
        else { return .ignored }
        switch move {
        case .open(let id): collapsed.remove(id)
        case .close(let id): collapsed.insert(id)
        case .go(let id):
            picked.click(id, restoring: false)
            cursor = id
            pendingScroll = id
        }
        return .handled
    }

    /// Opens or closes every timeline that embeds others, for a click on
    /// one's triangle with Option.
    private func toggleAllNested(like id: UUID) {
        if collapsed.contains(id) {
            collapsed = []
        } else {
            let rows = Self.rows(of: Self.nodes(of: project, sort: sort), collapsed: [])
            collapsed = Set(rows.filter(\.hasChildren).map(\.timelineID))
        }
    }

    private func toggleNested(_ id: UUID) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    /// What a drag of `id` carries, noted as the drag begins: the whole of
    /// every selected timeline, in browser order, when `id` is one of them,
    /// otherwise all of `id`. Dropped on the timeline each goes down
    /// embedded (not in itself), as clips do; dropped on an effect, the
    /// first is its input.
    static func dragPayload(from id: UUID, picked: BrowserSelection<UUID>, order: [UUID], in project: EditingProject) -> MediaDragPayload {
        let pieces = picked.dragged(from: id, in: order)
            .compactMap { project.timeline(id: $0) }
            .map { MediaPiece.timeline($0.id, from: .zero, to: $0.duration) }
        return MediaDragPayload.beginDrag(pieces)
    }

    /// `dragPayload` for `onDrag`, whose closure runs as the drag begins.
    /// `draggable`'s payload can wait for the drop (in a List it does), and
    /// until it is made the drag isn't noted, so the timeline refuses it.
    static func dragItem(from id: UUID, picked: BrowserSelection<UUID>, order: [UUID], in project: EditingProject) -> NSItemProvider {
        dragPayload(from: id, picked: picked, order: order, in: project).itemProvider()
    }

    /// What a menu on `id` acts on: everything selected when it is, in
    /// browser order, otherwise just it.
    private func targets(of id: UUID, in order: [UUID]) -> [UUID] {
        picked.dragged(from: id, in: order)
    }

    /// The triangle that shows or hides what a timeline embeds, or room for
    /// one, so names line up at each depth.
    @ViewBuilder
    private func disclosure(_ timeline: Timeline, _ listed: Row) -> some View {
        if listed.hasChildren {
            let isOpen = !collapsed.contains(timeline.id)
            DisclosureChevron(
                isExpanded: isOpen, label: "Timelines in \(timeline.name)",
                help: isOpen ? "Hide the timelines in \(timeline.name)" : "Show the timelines in \(timeline.name)",
                toggleAll: { toggleAllNested(like: timeline.id) }
            ) { toggleNested(timeline.id) }
        } else {
            Color.clear.frame(width: 12, height: 12)
        }
    }

    /// A timeline's menu, as a view of its own so that working out its
    /// items (which timelines each could go into, whether it is used) waits
    /// until the menu is shown: as `contextMenu`'s content directly, every
    /// row's was made on every redraw, as each click to select is, and in
    /// a project of many timelines a click took a third of a second.
    private struct Menu: View {
        let list: TimelinesList
        let id: UUID
        let order: [UUID]

        var body: some View { list.menu(id, order: order) }
    }

    /// A timeline's menu, in either layout. Embedding and duplicating act
    /// on everything selected when it is; with a range picked of it,
    /// embedding takes only the range.
    @ViewBuilder
    private func menu(_ id: UUID, order: [UUID]) -> some View {
        let targets = targets(of: id, in: order)
        let embeddable = targets.filter { project.canEmbed($0, into: activeTimelineID) }
        let range = picked.range.flatMap { range -> CMTimeRange? in
            guard range.item == id else { return nil }
            let timescale: CMTimeScale = 600
            return CMTimeRange(
                start: CMTime(seconds: range.start, preferredTimescale: timescale),
                end: CMTime(seconds: range.end, preferredTimescale: timescale)
            )
        }
        Button("Open") { open(id) }
            .disabled(id == activeTimelineID)
        if let onOpenInNewWindow {
            Button("Open in New Window") { onOpenInNewWindow(id) }
        }
        Divider()
        if let range {
            Button("Embed Range in Active Timeline") { onEmbed([id], range) }
                .disabled(!project.canEmbed(id, into: activeTimelineID))
        }
        Button(embeddable.count > 1 ? "Embed \(embeddable.count) Timelines in Active Timeline" : "Embed in Active Timeline") {
            onEmbed(embeddable, nil)
        }
        .disabled(embeddable.isEmpty)
        Button("Rename Timeline") {
            picked.click(id, restoring: layout == .filmstrips)
            renamingID = id
        }
        Button(targets.count > 1 ? "Duplicate \(targets.count) Timelines" : "Duplicate Timeline") {
            targets.forEach(onDuplicate)
        }
        let queries = targets.compactMap(findQuery(for:))
        Button("Find All") { finder?.show(queries) }
            .disabled(finder == nil || queries.allSatisfy { !project.isUsed($0.item) })
        Divider()
        // Any but the main timeline; asks first when others use it.
        let deletable = targets.filter(project.canDeleteTimeline)
        Button(deletable.count > 1 ? "Delete \(deletable.count) Timelines" : "Delete Timeline") { delete(deletable) }
            .disabled(deletable.isEmpty)
    }

    private func row(_ timeline: Timeline, _ listed: Row, order: [UUID]) -> some View {
        let isSelected = picked.contains(timeline.id)
        let isActive = timeline.id == activeTimelineID
        // The triangle level with the icon, which sits by the name, not
        // halfway down the two lines.
        return HStack(alignment: .timelineIcon, spacing: Design.Space.tight) {
            disclosure(timeline, listed)
                .alignmentGuide(.timelineIcon) { $0[VerticalAlignment.center] }
            label(timeline, isSelected: isSelected, isOnlySelection: isSelected && picked.items.count == 1, isActive: isActive)
        }
        .padding(.leading, CGFloat(listed.depth) * Design.Space.group)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .selectedRow(isSelected)
        // Each row on a shelf, run the list's full width whatever its
        // depth, so nested timelines read as rows of one table.
        .padding(.bottom, Design.Space.close / 2)
        .browserShelf(.bottom, bleed: Design.Space.step)
        .overlay {
            if dropHovered.lights(timeline.id) {
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .strokeBorder(Design.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        // Inside the press below: on the outside, the press's drag gesture
        // takes the mouse first and the timeline never starts a drag.
        .contentShape(Rectangle())
        .onDrag { Self.dragItem(from: timeline.id, picked: picked, order: order, in: project) }
        // Other timelines dropped on it go into it.
        .timelineDropTarget(TimelineDropPart(timelineID: timeline.id, part: 0), project: project, hovered: $dropHovered, onDrop: onEmbedInto)
        // On the press, with the system's click count and keys: a tap
        // gesture for the single click waits to rule out a double-click,
        // and quick clicks were lost (see `onMouseDown`).
        .onMouseDown { clicks in
            rowPress.claim()
            focused = true
            cursor = timeline.id
            let keys = NSApp.currentEvent?.modifierFlags ?? []
            if keys.contains(.command) {
                picked.commandClick(timeline.id)
            } else if keys.contains(.shift) {
                picked.shiftClick(timeline.id, in: order)
            } else {
                picked.click(timeline.id, restoring: false)
                if clicks == 2 { open(timeline.id) }
            }
        }
        .help(isActive ? "The timeline open in the editor" : "Double-click to open in the editor")
        .contextMenu { Menu(list: self, id: timeline.id, order: order) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Opens the timeline in the editor")
        .accessibilityAction { open(timeline.id) }
        .accessibilityAction(named: "Embed in active timeline") { embedOrRefuse(timeline.id) }
        .accessibilityAction(named: "Rename timeline") { renamingID = timeline.id }
        .accessibilityAction(named: "Duplicate timeline") { onDuplicate(timeline.id) }
        .accessibilityAction(named: "Delete timeline") { deleteOrRefuse(timeline.id) }
        .accessibilityAction(named: "Find All") { findAll(timeline.id) }
        .accessibilityAction(named: isSelected ? "Deselect" : "Add to selection") { picked.commandClick(timeline.id) }
        .accessibilityAction(named: collapsed.contains(timeline.id) ? "Show nested timelines" : "Hide nested timelines") {
            if listed.hasChildren {
                toggleNested(timeline.id)
            } else {
                RefusalNotice.shared.tell("\u{201C}\(timeline.name)\u{201D} has no timelines nested in it.")
            }
        }
    }

    /// The icon, and the name and duration over the settings.
    private func label(_ timeline: Timeline, isSelected: Bool, isOnlySelection: Bool, isActive: Bool) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.close) {
                    InlineNameField(
                        name: timeline.name,
                        isEditing: Binding(
                            get: { renamingID == timeline.id },
                            set: { editing in renamingID = editing ? timeline.id : nil }
                        ),
                        isSelected: isOnlySelection,
                        onCommit: { onRename(timeline.id, $0) }
                    )
                    .foregroundStyle(Design.textPrimary)
                    if isActive {
                        Text("Open")
                            .font(Design.Typeface.label)
                            .foregroundStyle(Design.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Text(timeline.duration.compactTimecode(frameRate: timeline.frameRate))
                        .font(Design.Typeface.numericSmall)
                        .foregroundStyle(Design.textSecondary)
                        .accessibilityLabel("\(timeline.duration.formatted) long")
                }
                Text(timeline.timebaseSummary)
                    .font(Design.Typeface.numericMicro)
                    .foregroundStyle(Design.textTertiary)
            }
        } icon: {
            Image(systemName: timeline.systemImage)
                .accessibilityHidden(true)
                .foregroundStyle(Design.ClipTone.nested.color)
                .alignmentGuide(.timelineIcon) { $0[VerticalAlignment.center] }
        }
    }

    /// One timeline's Embed and Delete, from VoiceOver in either layout: a
    /// note saying why where it can't be done.
    private func embedOrRefuse(_ id: UUID) {
        if project.canEmbed(id, into: activeTimelineID) {
            onEmbed([id], nil)
        } else {
            RefusalNotice.shared.tell(RefusalReason.embedding(id, into: activeTimelineID, of: project))
        }
    }

    private func deleteOrRefuse(_ id: UUID) {
        if !delete([id]) { refuseDeletingMain() }
    }

    /// Delete with only the main timeline picked, which every project keeps.
    private func refuseDeletingMain() {
        RefusalNotice.shared.tell("The main timeline can't be deleted: it is the one the project plays and exports.")
    }

    /// Drops the ranges remembered of timelines deleted, and fits the rest
    /// to their timelines' lengths now.
    private func keepRanges() {
        picked.forgetRanges { project.timeline(id: $0) == nil }
        picked.fitRanges { project.timeline(id: $0)?.duration.seconds }
    }

    private func open(_ id: UUID) {
        renamingID = nil
        picked.click(id, restoring: layout == .filmstrips)
        onOpen(id)
    }
}

private extension VerticalAlignment {
    /// The middle of a tree row's icon, for its disclosure triangle.
    enum TimelineIcon: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    static let timelineIcon = VerticalAlignment(TimelineIcon.self)
}
