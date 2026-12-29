import AppKit
import CoreMedia
import SwiftUI

/// A slim lane under the ruler showing a timeline's named sections.
/// Double-click empty space to make one five seconds long, double-click a
/// section to rename it (a click elsewhere saves the name, Escape cancels),
/// drag it to move it (Option-drag to copy it) and its edges to resize it.
/// Click selects it for Delete, Command- and Shift-click several, which move
/// together with the clips picked with them. Drawn, like the ruler, only across the visible part of the
/// timeline.
struct SectionLane: View {
    let sections: [TimelineSection]
    let viewport: TimelineViewport
    var picks = SectionPicks()
    /// The snap target near a time, leaving out a section's own edges; nil
    /// with snapping off or nothing near.
    let snap: (CMTime, UUID?) -> CMTime?
    let resolveMove: (UUID, CMTime) -> TimelineSection?
    let resolveEdge: (UUID, SectionEdge, CMTime) -> TimelineSection?
    let onSelect: (UUID) -> Void
    /// Makes a section over a range and returns its ID, or nil without room.
    let onCreate: (CMTime, CMTime) -> UUID?
    let onMove: (UUID, CMTime) -> Void
    /// Where an Option-drag would put a copy of a section with its start at
    /// a time, and making it.
    let resolveCopy: (UUID, CMTime) -> TimelineSection?
    let onCopy: (UUID, CMTime) -> Void
    let onSetEdge: (UUID, SectionEdge, CMTime) -> Void
    let onRename: (UUID, String) -> Void
    let onDelete: (UUID) -> Void
    let onSnapIndicator: (CMTime?) -> Void
    /// Its Color menu: a color for a section, or nil for its tone, and
    /// Other…, the color picker on it.
    var onSetColor: (UUID, BarColor?) -> Void = { _, _ in }
    var onPickColor: (UUID) -> Void = { _ in }
    /// Has a section follow the music or not, or with nil all of them; nil
    /// where the timeline's music isn't its own to follow.
    var onSetFollowsMusic: ((UUID?, Bool) -> Void)?
    /// What an edge of a section snaps to: as `snap`, and its own markers,
    /// which stay where they are. `snap` when nil.
    var snapEdge: ((CMTime, UUID) -> CMTime?)?
    /// What is done with several picked together.
    var group = SectionGroupActions()
    var frameRate = 24.0
    /// What the flags of the sections' markers do.
    var markers = MarkerActions()

    static let height: CGFloat = 20

    /// A move or resize in progress. After a drop it stays up until the
    /// edited section comes back down from the project, so the section
    /// doesn't flash back to where it was for a frame.
    @State private var draft: TimelineSection?
    /// Counts drops, so a timeout from an earlier one can't clear a later
    /// one's draft; nil when no drop is waiting for its edit.
    @State private var pendingDrop: Int?
    @State private var dropCount = 0
    /// Where an Option-drag's copy would land, the section staying put.
    @State private var copyDraft: TimelineSection?
    /// Whether a section is being moved (not resized), for the drop line.
    @State private var isMoving = false
    /// Escape during a move or resize, which drops it.
    @State private var escape = EscapableDrag()
    @State private var editingID: UUID?
    /// The section being named was just made by a double-click: Escape on
    /// its name takes it away again.
    @State private var isNewSection = false
    @State private var draftName = ""
    @FocusState private var isNameFocused: Bool
    /// The press that last selected a section (`ClickKeys.pressNumber`), so
    /// the drag after it doesn't select again.
    @State private var heardPress: Int?
    /// The press being held was on one of several picked, which stay picked
    /// for it to drag; let go without a drag, it picks that one alone.
    @State private var keptGroup = false
    /// How far the section being moved has taken the others picked along;
    /// nil when it moves alone.
    @State private var groupDelta: CMTime?
    /// Whether the drag has begun, for the edges to scroll the timeline.
    @State private var isDragging = false
    @Environment(TimelineAutoScroll.self) private var autoScroll: TimelineAutoScroll?
    /// The timecode over the pointer while a section or an edge of it is
    /// dragged.
    @Environment(DragTimecodeReadout.self) private var readout: DragTimecodeReadout?
    /// Making a section and naming it are one undo step, and none when
    /// Escape takes the section away again.
    @Environment(\.projectHistory) private var history

    private let space = "sectionLane"
    private let handleWidth: CGFloat = 6

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.22)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture(count: 2, coordinateSpace: .named(space)).onEnded { value in
                    let start = snapped(time(atX: value.location.x), excluding: nil)
                    history?.beginGesture(quietly: true)
                    if let id = onCreate(start, CMTimeAdd(start, EditingProject.defaultSectionLength)) {
                        beginRename(id, name: "")
                        isNewSection = true
                    } else {
                        history?.endGesture()
                    }
                })
            ForEach(sections) { section in
                sectionView(section, shown: shown(section))
            }
            // Over the sections, not in them: a press on one is its own.
            ForEach(sections) { section in
                ForEach(shown(section).placedMarkers) { marker in
                    MarkerFlag(
                        marker: marker, x: { viewport.x(atSeconds: $0.seconds) }, pixelsPerSecond: viewport.pixelsPerSecond,
                        frameRate: frameRate, height: Self.height - 4, actions: markers
                    )
                    .offset(y: 2)
                }
            }
            if let copyDraft {
                copyPreview(copyDraft)
            }
            // Where the moved section, or its copy, will start.
            if isMoving, let landing = copyDraft ?? draft ?? movedSection {
                InsertionLine(axis: .vertical)
                    .frame(height: Self.height)
                    .offset(x: viewport.x(atSeconds: landing.start.seconds) - 3.5)
            }
        }
        .frame(width: viewport.width, height: Self.height, alignment: .topLeading)
        .clipped()
        .coordinateSpace(.named(space))
        .onChange(of: sections) { _, _ in
            if pendingDrop != nil { endDrop() }
        }
        .onDisappear { commitRename() }
        .help("Sections: double-click empty space to add one, double-click one to rename it")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    /// The first of the sections being moved together.
    private var movedSection: TimelineSection? {
        groupDelta == nil ? nil : sections.first { picks.ids.contains($0.id) }.map(shown)
    }

    /// A section where a drag has it.
    private func shown(_ section: TimelineSection) -> TimelineSection {
        if let draft, draft.id == section.id { return draft }
        if let delta = picks.movedBy, picks.ids.contains(section.id) { return section.moved(by: delta) }
        return section
    }

    /// `section` as the project has it, drawn as `shown` (the draft while
    /// dragging). The gestures measure from `section`: measuring from the
    /// draft would add each drag step to the last one's result, so the
    /// section ran away from the pointer and its drop was never saved.
    private func sectionView(_ section: TimelineSection, shown: TimelineSection) -> some View {
        let minX = viewport.x(atSeconds: shown.start.seconds)
        let maxX = viewport.x(atSeconds: shown.end.seconds)
        // Narrow sections keep a middle to grab for moving.
        let handle = min(handleWidth, max(2, (maxX - minX) / 3))
        let isSelected = picks.ids.contains(section.id)
        let tone = Self.tone(of: shown)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .fill(Design.clipFill(tone, selected: isSelected))
                .overlay {
                    RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                        .strokeBorder(isSelected ? Design.textOnColor.opacity(0.95) : tone.opacity(0.85), lineWidth: isSelected ? 1.5 : 1)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                        .strokeBorder(Design.bevelEdge, lineWidth: 1)
                }
            if editingID == section.id {
                TextField(section.name, text: $draftName)
                    .textFieldStyle(.plain)
                    .font(Design.Typeface.label)
                    .padding(.horizontal, Design.Space.tight)
                    .focused($isNameFocused)
                    .onSubmit { commitRename() }
                    .onExitCommand { cancelRename() }
                    // Its whole name is selected (`FieldTextSelection`).
                    .onAppear { isNameFocused = true }
                    .onChange(of: isNameFocused) { _, focused in if !focused { commitRename() } }
            } else {
                HStack(spacing: 3) {
                    if section.followsMusic {
                        // Faint while there is no song in it to follow.
                        Image(systemName: "music.note")
                            .font(Design.Typeface.micro)
                            .opacity(section.music == nil ? 0.45 : 1)
                    }
                    Text(section.name)
                        .font(Design.Typeface.label.weight(.medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Design.ink(on: shown.color, selected: isSelected, over: .rail))
                .padding(.horizontal, Design.Space.tight)
            }
            edgeHandle(section, edge: .start, atX: 0, width: handle)
            edgeHandle(section, edge: .end, atX: maxX - minX, width: handle)
        }
        .frame(width: max(2, maxX - minX), height: Self.height - 4, alignment: .leading)
        .contentShape(Rectangle())
        // The move is the section's own gesture, so an edge handle's resize
        // (on a view inside it) takes precedence instead of both running:
        // as a simultaneous gesture, grabbing an edge also moved the
        // section, and the two fought over the draft.
        .gesture(moveGesture(section))
        // Selecting happens on the mouse-down itself. SwiftUI's tap gestures
        // held a single click back while they waited to see whether a
        // second one followed. The system's click count gives the
        // double-click, with the user's own double-click interval. Each
        // press is told apart by its number rather than by the event being
        // handled, which may be a later one on a busy Mac.
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(space)).onChanged { _ in
                guard heardPress != ClickKeys.pressNumber else { return }
                heardPress = ClickKeys.pressNumber
                keptGroup = false
                let click = SelectClick.current
                if click != .only {
                    group.onClick(section.id, click)
                } else if ClickKeys.clickCount == 2 {
                    beginRename(section.id, name: section.name)
                } else if group.picks().isInGroup(section.id) {
                    keptGroup = true
                } else {
                    onSelect(section.id)
                }
            }
            .onEnded { value in
                // A click, not a drag of them all.
                if keptGroup, hypot(value.translation.width, value.translation.height) < 3 { onSelect(section.id) }
                keptGroup = false
            }
        )
        .contextMenu {
            Button("Rename…") { beginRename(section.id, name: section.name) }
            BarColorMenu(
                current: section.color,
                onSet: { onSetColor(section.id, $0) },
                onPickOther: { onPickColor(section.id) }
            )
            if let onSetFollowsMusic {
                Divider()
                Toggle("Follow Music", isOn: Binding(get: { section.followsMusic }, set: { onSetFollowsMusic(section.id, $0) }))
                Toggle("All Sections Follow Music", isOn: Binding(
                    get: { sections.allSatisfy(\.followsMusic) }, set: { onSetFollowsMusic(nil, $0) }
                ))
            }
            Divider()
            Button(picks.isInGroup(section.id) ? "Delete Selection" : "Delete Section", role: .destructive) { onDelete(section.id) }
        }
        .accessibilityElement(children: editingID == section.id ? .contain : .ignore)
        .accessibilityLabel("Section \(section.name)")
        .accessibilityValue("from \(section.start.formatted) to \(section.end.formatted)\(section.followsMusic ? ", follows the music" : "")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect(section.id) }
        .accessibilityActions {
            Button(isSelected ? "Remove from selection" : "Add to selection") { group.onClick(section.id, .toggle) }
            Button("Rename section") { beginRename(section.id, name: section.name) }
            Button("Choose color…") { onPickColor(section.id) }
            if section.color != nil { Button("Use default color") { onSetColor(section.id, nil) } }
            if let onSetFollowsMusic {
                Button(section.followsMusic ? "Stop following music" : "Follow music") { onSetFollowsMusic(section.id, !section.followsMusic) }
                let all = sections.allSatisfy(\.followsMusic)
                Button(all ? "Stop all sections following music" : "Have all sections follow music") { onSetFollowsMusic(nil, !all) }
            }
            Button(picks.isInGroup(section.id) ? "Delete selection" : "Delete section") { onDelete(section.id) }
        }
        .offset(x: minX, y: 2)
    }

    private func edgeHandle(_ section: TimelineSection, edge: SectionEdge, atX x: CGFloat, width: CGFloat) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: width, height: Self.height - 4)
            .contentShape(Rectangle())
            .offset(x: x - width / 2)
            .gesture(
                // In window coordinates, as the timeline's edges scroll by.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        guard escape.follow(onEscape: cancelDrag) else { return }
                        followDrag(at: value.location) { resize(section, edge: edge, by: value.translation.width) }
                    }
                    .onEnded { _ in
                        endFollowing()
                        guard escape.end() else { return }
                        readout?.hide()
                        onSnapIndicator(nil)
                        if let draft, draft != section {
                            commitDrop { onSetEdge(section.id, edge, edge == .start ? draft.start : draft.end) }
                        } else {
                            endDrop()
                        }
                    }
            )
            .pointerStyle(.columnResize)
    }

    /// The edge of `section` dragged by `translation`, and what has been
    /// scrolled under it.
    private func resize(_ section: TimelineSection, edge: SectionEdge, by translation: CGFloat) {
        let original = edge == .start ? section.start : section.end
        let proposed = CMTimeAdd(original, delta(translation + (autoScroll?.scrolled ?? 0)))
        let target = snapEdge.map { $0(proposed, section.id) } ?? snap(proposed, section.id)
        onSnapIndicator(target)
        let resized = resolveEdge(section.id, edge, target ?? proposed)
        showDraft(resized)
        if let resized { readout?.show(edge == .start ? resized.start : resized.end, from: original) }
    }

    /// Places what is dragged, again after each step the timeline scrolls
    /// with the pointer at its left or right edge.
    private func followDrag(at pointer: CGPoint, _ place: @escaping () -> Void) {
        if !isDragging {
            isDragging = true
            autoScroll?.begin()
        }
        place()
        autoScroll?.track(pointerX: pointer.x) { if !escape.isCancelled { place() } }
    }

    private func endFollowing() {
        isDragging = false
        autoScroll?.end()
    }

    /// A section's own color, else the sections' tone.
    private static func tone(of section: TimelineSection) -> Color {
        section.color.map(Design.color) ?? Design.section
    }

    /// An Option-drag's copy where it would land: the section's colour,
    /// lighter and outlined in dashes, as a clip's is.
    private func copyPreview(_ copy: TimelineSection) -> some View {
        let minX = viewport.x(atSeconds: copy.start.seconds)
        let maxX = viewport.x(atSeconds: copy.end.seconds)
        return RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
            .fill(Self.tone(of: copy).opacity(0.45))
            .overlay {
                RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                    .strokeBorder(Design.textOnColor.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            .overlay(alignment: .leading) {
                Text(copy.name)
                    .font(Design.Typeface.label.weight(.medium))
                    .foregroundStyle(Design.ink(on: copy.color, selected: false, over: .rail))
                    .lineLimit(1)
                    .padding(.horizontal, Design.Space.tight)
            }
            .frame(width: max(2, maxX - minX), height: Self.height - 4)
            .offset(x: minX, y: 2)
            .decorative()
    }

    private func moveGesture(_ section: TimelineSection) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                guard escape.follow(onEscape: cancelDrag) else { return }
                followDrag(at: value.location) { move(section, by: value.translation.width) }
            }
            .onEnded { _ in
                endFollowing()
                guard escape.end() else { return }
                readout?.hide()
                onSnapIndicator(nil)
                isMoving = false
                CopyDragCursor.end()
                if let copy = copyDraft {
                    copyDraft = nil
                    onCopy(section.id, copy.start)
                } else if let delta = groupDelta {
                    if delta != .zero { group.onMove(delta) }
                    endGroup()
                } else if let draft, draft.start != section.start {
                    commitDrop { onMove(section.id, draft.start) }
                } else {
                    endDrop()
                }
            }
    }

    /// `section` dragged by `translation`, and what has been scrolled under
    /// it, with those picked with it.
    private func move(_ section: TimelineSection, by translation: CGFloat) {
        var start = CMTimeAdd(section.start, delta(translation + (autoScroll?.scrolled ?? 0)))
        // Whichever end, or marker on it, is nearest a target snaps.
        var nearest: (start: CMTime, target: CMTime, gap: Double)?
        for offset in [.zero, section.duration] + section.placedMarkers.map({ CMTimeSubtract($0.time, section.start) }) {
            let time = CMTimeAdd(start, offset)
            guard let target = snap(time, section.id) else { continue }
            let gap = abs(CMTimeSubtract(target, time).seconds)
            if gap < nearest?.gap ?? .infinity { nearest = (CMTimeSubtract(target, offset), target, gap) }
        }
        if let nearest { start = nearest.start }
        onSnapIndicator(nearest?.target)
        isMoving = true
        // Option leaves the section where it is and shows its copy.
        let landing: TimelineSection?
        if CopyDragCursor.update() {
            showDraft(nil)
            endGroup()
            landing = resolveCopy(section.id, start)
            copyDraft = landing
        } else if group.picks().isInGroup(section.id) {
            copyDraft = nil
            showDraft(nil)
            let delta = group.resolveMove(CMTimeSubtract(start, section.start))
            if groupDelta != delta {
                groupDelta = delta
                group.onPreview(delta)
            }
            landing = section.moved(by: delta)
        } else {
            copyDraft = nil
            landing = resolveMove(section.id, start)
            showDraft(landing)
        }
        if let landing { readout?.show(landing.start, from: section.start) }
    }

    private func endGroup() {
        guard groupDelta != nil else { return }
        groupDelta = nil
        group.onPreview(nil)
    }

    /// Escape during a move or resize: the section goes back to where it
    /// was, nothing edited, and the rest of the drag is ignored.
    private func cancelDrag() {
        readout?.hide()
        onSnapIndicator(nil)
        isMoving = false
        CopyDragCursor.end()
        copyDraft = nil
        endFollowing()
        endGroup()
        endDrop()
    }

    private func showDraft(_ section: TimelineSection?) {
        pendingDrop = nil
        draft = section
    }

    /// Commits a drop and keeps showing the draft until the edited section
    /// arrives. If it never does (the edit was refused), the draft goes
    /// after a moment.
    private func commitDrop(_ commit: () -> Void) {
        dropCount += 1
        let drop = dropCount
        pendingDrop = drop
        commit()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            if pendingDrop == drop { endDrop() }
        }
    }

    private func endDrop() {
        pendingDrop = nil
        draft = nil
    }

    private func beginRename(_ id: UUID, name: String) {
        onSelect(id)
        draftName = name
        editingID = id
        isNewSection = false
    }

    /// Escape on the name: it stays as it was, and a section just made
    /// for it is taken away, as cancelling the double-click that made it.
    private func cancelRename() {
        let made = isNewSection ? editingID : nil
        editingID = nil
        isNewSection = false
        NSApp.keyWindow?.makeFirstResponder(nil)
        if let made {
            onDelete(made)
            // The project is as it was before the double-click, so no step
            // is left: Undo can't bring back a section never kept.
            endNewSection()
        }
    }

    /// Ends the gesture a double-click began for a new section, once the
    /// edits above have reached the project.
    private func endNewSection() {
        Task { @MainActor in history?.endGesture() }
    }

    /// An empty name keeps the one it had.
    private func commitRename() {
        let wasNew = isNewSection
        isNewSection = false
        // Made and named as one step: "Add Section “Chorus”".
        defer { if wasNew { endNewSection() } }
        guard let id = editingID else { return }
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        editingID = nil
        if !name.isEmpty { onRename(id, name) }
    }

    private func time(atX x: CGFloat) -> CMTime {
        CMTime(seconds: max(0, viewport.seconds(atX: x)), preferredTimescale: 600)
    }

    private func snapped(_ time: CMTime, excluding owner: UUID?) -> CMTime {
        snap(time, owner) ?? time
    }

    private func delta(_ translation: CGFloat) -> CMTime {
        CMTime(seconds: Double(translation / viewport.pixelsPerSecond), preferredTimescale: 600)
    }
}

/// Which sections are picked, for the lane to draw them.
struct SectionPicks: Equatable {
    var ids: Set<UUID> = []
    /// Whether they are picked with others, or with clips.
    var isGroup = false
    /// How far a drag of what is picked has taken it.
    var movedBy: CMTime?

    func isInGroup(_ id: UUID) -> Bool { isGroup && ids.contains(id) }
}

/// What the lane does with sections picked together, and with clips.
struct SectionGroupActions {
    /// What is picked now, for a gesture that began before it was.
    var picks: () -> SectionPicks = { SectionPicks() }
    /// A Command- or Shift-click.
    var onClick: (UUID, SelectClick) -> Void = { _, _ in }
    /// How far they can go together toward a distance.
    var resolveMove: (CMTime) -> CMTime = { $0 }
    var onPreview: (CMTime?) -> Void = { _ in }
    var onMove: (CMTime) -> Void = { _ in }
}

private extension TimelineSection {
    func moved(by delta: CMTime) -> TimelineSection {
        var section = self
        section.start = CMTimeAdd(start, delta)
        section.end = CMTimeAdd(end, delta)
        return section
    }
}
