import AppKit
import CoreMedia
import SwiftUI

/// A timeline's strip as the skimmer's item, apart from the Assets tab's.
struct TimelineStripID: Hashable {
    let timelineID: UUID
}

/// The Timelines tab laid out as the Assets tab is: each timeline a
/// filmstrip of its own frames (`TimelinePreview`), in the tree's order
/// read top to bottom, with its name, settings and duration. Skimming one
/// shows it in the viewer, and selecting works as for clips: a click
/// selects, Command- and Shift-click add, dragging across a strip picks a
/// range, and a double-click opens the timeline. The parts other
/// timelines embed are underlined in red. See docs/browser.md, "Tabs".
struct TimelineFilmstrips: View {
    let project: EditingProject
    let activeTimelineID: UUID
    /// The timelines in the tab's order.
    let order: [UUID]
    @Binding var picked: BrowserSelection<UUID>
    @Binding var renamingID: UUID?
    /// The parts of timelines a drag that they take is over.
    @Binding var dropHovered: Set<TimelineDropPart>
    let onOpen: (UUID) -> Void
    let onRename: (UUID, String) -> Void
    /// Puts timelines dropped on one into it (`TimelinesList.onEmbedInto`).
    let onEmbedInto: (MediaDragPayload, UUID) -> Bool
    /// VoiceOver's Embed, Duplicate, Delete and Find All, as on the list's
    /// rows.
    let onEmbed: (UUID) -> Void
    let onDuplicate: (UUID) -> Void
    let onDelete: (UUID) -> Void
    let onFindAll: (UUID) -> Void
    /// A timeline to scroll to; nil once there.
    var revealing: Binding<UUID?> = .constant(nil)
    /// The menu of a timeline, shared with the list.
    let menu: (UUID) -> AnyView

    @Environment(BrowserSkim.self) private var skim: BrowserSkim?
    @Environment(TimelinePreviews.self) private var windowPreviews: TimelinePreviews?
    @AppStorage(Preferences.browserSkimming) private var skimming = true
    @AppStorage(Preferences.thumbnailInterval) private var interval = ThumbnailInterval.all
    @AppStorage(Preferences.thumbnailSize) private var thumbnailSize = ThumbnailSize.medium
    @FocusState private var focused: Bool
    @Environment(ActivePanel.self) private var activePanel: ActivePanel?
    @State private var width: CGFloat = 300
    @State private var height: CGFloat = 0
    /// A press on a timeline, which the list's own click leaves alone.
    @State private var timelinePress = PressClaim()
    /// A range being dragged out: its timeline, and the end that stays.
    @State private var rangeDrag: (timelineID: UUID, anchor: Double)?
    /// The timeline the keyboard last moved to or clicked.
    @State private var cursor: UUID?
    /// The timeline just opened by double-clicking its strip, which isn't
    /// skimmed again until the pointer leaves the strip: the viewer shows
    /// it at its playhead.
    @State private var openedFromStrip: UUID?
    /// The line of the timeline the arrow keys went to, to scroll to; nil
    /// once there.
    @State private var pendingScroll: String?

    private static let padding: CGFloat = 10

    /// One line of the tab: a timeline's title, or a row of its strip.
    /// Each has an ID of its own, so the lazy stack keeps them apart.
    private enum Line: Identifiable {
        case title(Timeline)
        case strip(Timeline, FilmstripLayout, row: Int, used: [SecondsSpan])

        var id: String {
            switch self {
            case .title(let timeline): "title-\(timeline.id)"
            case .strip(let timeline, _, let row, _): TimelineFilmstrips.stripLine(timeline.id, row: row)
            }
        }
    }

    private nonisolated static func stripLine(_ timelineID: UUID, row: Int) -> String { "strip-\(timelineID)-\(row)" }

    private func lines() -> [Line] {
        order.compactMap { project.timeline(id: $0) }.flatMap { timeline -> [Line] in
            let layout = layout(of: timeline)
            let used = usedSeconds(of: timeline)
            return [.title(timeline)] + (0..<layout.rowCount).map { .strip(timeline, layout, row: $0, used: used) }
        }
    }

    var body: some View {
        ScrollViewReader { scroller in
            list
                // No further than it takes to show it.
                .onChange(of: pendingScroll) { _, line in
                    guard let line else { return }
                    scroller.scrollTo(line)
                    pendingScroll = nil
                }
                // Its strip's first row, which it has at any width, so its
                // title comes with it.
                .onChange(of: revealing.wrappedValue, initial: true) { _, id in
                    guard let id else { return }
                    revealing.wrappedValue = nil
                    cursor = id
                    pendingScroll = Self.stripLine(id, row: 0)
                }
        }
    }

    /// The line to scroll to so a timeline stepped to shows: going down,
    /// its strip's last row, so its pictures come up with its title,
    /// unless they are too tall for that.
    private func line(showing id: UUID, goingDown down: Bool) -> String? {
        guard let timeline = project.timeline(id: id) else { return nil }
        let layout = layout(of: timeline)
        let fits = layout.rowCount > 0 && CGFloat(layout.rowCount) * layout.rowPitch < height * 0.8
        return (down && fits ? Line.strip(timeline, layout, row: layout.rowCount - 1, used: []) : .title(timeline)).id
    }

    /// The window's previews; the app's, outside an editor's window.
    private var previewStore: TimelinePreviews { windowPreviews ?? .shared }

    @ViewBuilder
    private var list: some View {
        let previews = previewStore.previews(of: order, in: project)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines()) { line in
                    switch line {
                    case .title(let timeline):
                        title(timeline)
                            .overlay { dropLight(timeline) }
                            .timelineDropTarget(
                                TimelineDropPart(timelineID: timeline.id, part: 0), project: project, hovered: $dropHovered, onDrop: onEmbedInto
                            )
                            .padding(.top, Design.Space.step)
                            .padding(.bottom, Design.Space.tight)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            // A rule parts each timeline from the one
                            // before, as in the Assets tab's filmstrips.
                            .overlay(alignment: .top) {
                                if timeline.id != order.first {
                                    Groove(weight: .rule).padding(.horizontal, -Self.padding)
                                }
                            }
                    case .strip(let timeline, let layout, let row, let used):
                        strip(timeline, preview: previews[timeline.id], layout: layout, row: row, used: used)
                            .overlay { dropLight(timeline) }
                            .timelineDropTarget(
                                TimelineDropPart(timelineID: timeline.id, part: row + 1), project: project, hovered: $dropHovered, onDrop: onEmbedInto
                            )
                            .padding(.bottom, FilmstripLayout.rowSpacing)
                    }
                }
            }
            .padding(.horizontal, Self.padding)
            .padding(.bottom, Design.Space.group)
            // Clicking off the timelines, below them included, picks nothing.
            // The tap hears clicks on the timelines too, which they have
            // already acted on.
            .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !timelinePress.isClaimed else { return }
                focused = true
                picked.clear()
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            width = $0.width
            height = $0.height
        }
        .focusable()
        .focused($focused)
        .listFocus(of: .browser, $focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return, .escape, "i", "o"]) { press in
            handleKey(press, previews: previews) ? .handled : .ignored
        }
        // As in the Assets tab: leaving the browser, or its keyboard, gives
        // the viewer back to the timeline being edited.
        .onPointerLeaving {
            if skimming { skim?.end() }
        }
        .onChange(of: focused) { _, focused in
            if !focused, !ClipBinDrawer.isPlaying(in: skim) { skim?.end() }
        }
        // Out of sight, no preview is kept or built, and none is skimmed.
        .onDisappear {
            skim?.end()
            previewStore.releaseAll()
        }
        .sunken(.sunken)
    }

    /// The accent outline on every part of a timeline while a drag it takes
    /// is over it, so the whole timeline reads as the target.
    @ViewBuilder
    private func dropLight(_ timeline: Timeline) -> some View {
        if dropHovered.lights(timeline.id) {
            RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous)
                .strokeBorder(Design.accent, lineWidth: 2)
                .padding(-2)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Layout

    private func cellSize(of timeline: Timeline) -> CGSize {
        let aspect = timeline.shownSize.height > 0 ? timeline.shownSize.width / timeline.shownSize.height : 16.0 / 9
        return CGSize(width: (thumbnailSize.height * aspect).rounded(), height: thumbnailSize.height)
    }

    private func layout(of timeline: Timeline) -> FilmstripLayout {
        FilmstripLayout(
            duration: timeline.duration.seconds, interval: interval, cellSize: cellSize(of: timeline),
            width: width - Self.padding * 2
        )
    }

    /// What other timelines embed of `timeline`, in seconds into it, joined
    /// where they overlap.
    private func usedSeconds(of timeline: Timeline) -> [SecondsSpan] {
        FilmstripLayout.joined(project.usedRanges(ofTimeline: timeline.id).map {
            SecondsSpan(start: max(0, $0.start.seconds), end: min(timeline.duration.seconds, $0.end.seconds))
        })
    }

    // MARK: - Titles

    private func title(_ timeline: Timeline) -> some View {
        let isSelected = picked.contains(timeline.id)
        let isActive = timeline.id == activeTimelineID
        return HStack(alignment: .firstTextBaseline, spacing: Design.Space.tight) {
            Image(systemName: timeline.systemImage)
                .font(Design.Typeface.micro)
                .foregroundStyle(Design.ClipTone.nested.color)
            InlineNameField(
                name: timeline.name,
                isEditing: Binding(
                    get: { renamingID == timeline.id },
                    set: { editing in renamingID = editing ? timeline.id : nil }
                ),
                isSelected: isSelected && picked.items.count == 1 && picked.range == nil,
                onCommit: { onRename(timeline.id, $0) }
            )
            .font(Design.Typeface.label)
            .foregroundStyle(isSelected ? Design.accent : Design.textPrimary)
            if isActive {
                Text("Open")
                    .font(Design.Typeface.micro)
                    .foregroundStyle(Design.textSecondary)
            }
            Text(timeline.timebaseSummary)
                .font(Design.Typeface.numericMicro)
                .foregroundStyle(Design.textTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .contentShape(Rectangle())
        // Dragged by its name, as from the list: onto the timeline, or onto
        // an effect that takes an input. Inside the press below, whose drag
        // gesture would otherwise take the mouse first.
        .onDrag { TimelinesList.dragItem(from: timeline.id, picked: picked, order: order, in: project) }
        .onMouseDown { clicks in
            timelinePress.claim()
            focused = true
            cursor = timeline.id
            let keys = NSApp.currentEvent?.modifierFlags ?? []
            if keys.contains(.command) {
                picked.commandClick(timeline.id)
            } else if keys.contains(.shift) {
                picked.shiftClick(timeline.id, in: order)
            } else {
                picked.click(timeline.id)
                if clicks == 2 { onOpen(timeline.id) }
            }
        }
        .contextMenu { menu(timeline.id) }
        .help(isActive ? "The timeline open in the editor" : "Double-click to open in the editor")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityName(timeline))
        .accessibilityValue(isSelected ? "selected" : "")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint("Opens the timeline in the editor")
        .modifier(TitleActions(strips: self, timeline: timeline, isSelected: isSelected))
    }

    /// The title's VoiceOver actions, apart so the title type-checks in
    /// reasonable time.
    private struct TitleActions: ViewModifier {
        let strips: TimelineFilmstrips
        let timeline: Timeline
        let isSelected: Bool

        func body(content: Content) -> some View {
            content
                .accessibilityAction { strips.onOpen(timeline.id) }
                .accessibilityAction(named: isSelected ? "Deselect" : "Add to selection") { strips.picked.commandClick(timeline.id) }
                .accessibilityAction(named: "Skim Forward") { strips.skimStep(timeline, seconds: 1) }
                .accessibilityAction(named: "Skim Back") { strips.skimStep(timeline, seconds: -1) }
                .accessibilityAction(named: "Set Range Start") { strips.setRangeEnd(.start, of: timeline) }
                .accessibilityAction(named: "Set Range End") { strips.setRangeEnd(.end, of: timeline) }
                .accessibilityAction(named: "Embed in active timeline") { strips.onEmbed(timeline.id) }
                .accessibilityAction(named: "Rename timeline") { strips.renamingID = timeline.id }
                .accessibilityAction(named: "Duplicate timeline") { strips.onDuplicate(timeline.id) }
                .accessibilityAction(named: "Delete timeline") { strips.onDelete(timeline.id) }
                .accessibilityAction(named: "Find All") { strips.onFindAll(timeline.id) }
        }
    }

    private func accessibilityName(_ timeline: Timeline) -> String {
        var parts = [timeline.isPattern ? "\(timeline.name), pattern" : timeline.name, timecode(timeline.duration.seconds, timeline), timeline.timebaseSummary]
        if timeline.id == activeTimelineID { parts.append("open") }
        if !project.usedRanges(ofTimeline: timeline.id).isEmpty { parts.append("embedded in a timeline") }
        if let range = picked.range, range.item == timeline.id {
            parts.append("range \(timecode(range.start, timeline)) to \(timecode(range.end, timeline))")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Strips

    private func strip(
        _ timeline: Timeline, preview: TimelinePreview?, layout: FilmstripLayout, row: Int, used: [SecondsSpan]
    ) -> some View {
        let rowTop = CGFloat(row) * layout.rowPitch
        let range = picked.range?.item == timeline.id ? picked.range : nil
        return FilmstripStrip(
            layout: layout, row: row,
            isSelected: picked.contains(timeline.id) && range == nil,
            range: range.map { SecondsSpan(start: $0.start, end: $0.end) },
            handles: timeline.isOnePicture ? nil : picked.handled(timeline.id, duration: layout.duration),
            used: used,
            durationText: row == 0 ? timecode(timeline.duration.seconds, timeline) : nil,
            picture: { cell in
                TimelineFrame(preview: preview, time: CMTime(seconds: cell.start, preferredTimescale: 600), height: layout.cellSize.height)
            },
            top: { EmptyView() }
        )
        .overlay(alignment: .topLeading) {
            if let skim {
                SkimLine(skim: skim, item: TimelineStripID(timelineID: timeline.id), layout: layout, row: row)
            }
        }
        .overlay {
            FilmstripMouseView(
                item: TimelineStripID(timelineID: timeline.id),
                rowOffset: rowTop,
                onDown: { point, flags in pressBegan(timeline, layout: layout, at: point, flags: flags) },
                onPress: { press in pressed(press, timeline: timeline, preview: preview, layout: layout) },
                dragText: { point, flags in dragText(timeline, preview: preview, layout: layout, at: point, flags: flags) },
                isOnHandle: { point in !timeline.isOnePicture && picked.handle(of: timeline.id, at: point, in: layout) != nil },
                onHover: { point in
                    guard let point else {
                        if openedFromStrip == timeline.id { openedFromStrip = nil }
                        return
                    }
                    if skimming, openedFromStrip != timeline.id, let preview {
                        skim(timeline, preview: preview, at: layout.seconds(at: point))
                    }
                }
            )
        }
        .contextMenu { menu(timeline.id) }
        // The title line is the timeline for VoiceOver; the pictures add nothing.
        .accessibilityHidden(true)
    }

    /// What a drag from `point` carries, as in the Assets tab: the range when
    /// it starts inside the timeline's range, otherwise the timeline, or
    /// every selected timeline when it is one of them. The picture that
    /// follows the pointer is the first one's frame there once made, else a
    /// tile of the nested clips' colour, with the count as for clips.
    private func dragText(
        _ timeline: Timeline, preview: TimelinePreview?, layout: FilmstripLayout, at point: CGPoint, flags: NSEvent.ModifierFlags
    ) -> (text: String, image: NSImage)? {
        // Dragged to the timeline, the viewer goes back to showing it.
        skim?.end()
        let payload: MediaDragPayload
        var start = CMTime.zero
        if let range = picked.range, range.item == timeline.id, range.contains(layout.seconds(at: point)) {
            start = CMTime(seconds: range.start, preferredTimescale: 600)
            payload = MediaDragPayload.beginDrag([.timeline(timeline.id, from: start, to: CMTime(seconds: range.end, preferredTimescale: 600))])
        } else {
            if !picked.contains(timeline.id) {
                // A quick Command- or Shift-click that slipped keeps what
                // was picked before, as in the Assets tab.
                picked.joinForDrag(timeline.id, adding: flags.contains(.command), extending: flags.contains(.shift), in: order)
                cursor = timeline.id
            }
            payload = TimelinesList.dragPayload(from: timeline.id, picked: picked, order: order, in: project)
        }
        guard !payload.pieces.isEmpty else { return nil }
        let image = BrowserDragImage.make(
            picture: preview?.cachedImage(at: start, height: layout.cellSize.height), symbol: timeline.systemImage,
            tone: NSColor(Design.ClipTone.nested.color), size: layout.cellSize, count: payload.pieces.count
        )
        return (payload.text, image)
    }

    /// Whether a press tracks a range once it moves: on a handle, or off
    /// what is selected (with Option, anywhere), as in the Assets tab. A
    /// pattern of one frame has no part to pick, so it is always dragged.
    private func pressBegan(_ timeline: Timeline, layout: FilmstripLayout, at point: CGPoint, flags: NSEvent.ModifierFlags) -> Bool {
        timelinePress.claim()
        focused = true
        guard !timeline.isOnePicture else { return false }
        if let fixed = picked.handle(of: timeline.id, at: point, in: layout) {
            rangeDrag = (timeline.id, fixed)
            return true
        }
        guard flags.isDisjoint(with: [.command, .shift]) else { return false }
        let seconds = layout.seconds(at: point)
        guard flags.contains(.option) || !picked.pressDrags(timeline.id, at: seconds) else { return false }
        rangeDrag = (timeline.id, snapped(seconds, timeline))
        return true
    }

    private func pressed(_ press: FilmstripPress, timeline: Timeline, preview: TimelinePreview?, layout: FilmstripLayout) {
        switch press {
        case .click(let point, let flags, let clickCount):
            rangeDrag = nil
            cursor = timeline.id
            if flags.contains(.command) {
                picked.commandClick(timeline.id)
            } else if flags.contains(.shift) {
                picked.shiftClick(timeline.id, in: order)
            } else if !picked.clickKeepsRange(of: timeline.id, at: point, in: layout) {
                picked.click(timeline.id, at: layout.seconds(at: point))
                if clickCount >= 2 {
                    openedFromStrip = timeline.id
                    onOpen(timeline.id)
                } else if !skimming, let preview {
                    skim(timeline, preview: preview, at: layout.seconds(at: point))
                }
            }
        case .track(let point):
            guard let rangeDrag, rangeDrag.timelineID == timeline.id else { return }
            let duration = timeline.duration.seconds
            picked.setRange(of: timeline.id, from: rangeDrag.anchor, to: snapped(layout.seconds(at: point), timeline), duration: duration)
            if let preview { skim(timeline, preview: preview, at: layout.seconds(at: point)) }
        case .endTrack:
            rangeDrag = nil
            // A drag too short to span a frame picks the whole timeline.
            if let range = picked.range, range.item == timeline.id, range.end - range.start < 1 / max(timeline.frameRate, 1) {
                picked.click(timeline.id)
            }
        }
    }

    // MARK: - Skimming

    private func skim(_ timeline: Timeline, preview: TimelinePreview, at seconds: Double) {
        let target = BrowserSkim.Target(
            item: TimelineStripID(timelineID: timeline.id),
            source: .timeline(preview, name: timeline.name, frameRate: timeline.frameRate),
            start: .zero, duration: timeline.duration
        )
        skim?.skim(target, at: snapped(seconds, timeline))
    }

    /// Where `timeline` is skimmed, in seconds into it; nil when it isn't.
    private func skimmed(_ timeline: Timeline) -> Double? {
        guard let skim, skim.target?.item == AnyHashable(TimelineStripID(timelineID: timeline.id)) else { return nil }
        return skim.seconds
    }

    private func skimStep(_ timeline: Timeline, seconds: Double) {
        // Asked for with the rest, which a lone request would let go.
        guard let preview = previewStore.previews(of: order, in: project)[timeline.id] else { return }
        skim(timeline, preview: preview, at: (skimmed(timeline) ?? 0) + seconds)
    }

    /// Sets the start or end of the range where `timeline` is skimmed,
    /// keeping the other end (or the timeline's own); false when it isn't
    /// skimmed.
    @discardableResult
    private func setRangeEnd(_ end: BrowserSelection<UUID>.RangeEnd, of timeline: Timeline) -> Bool {
        guard !timeline.isOnePicture, let at = skimmed(timeline) else { return false }
        picked.setRangeEnd(end, of: timeline.id, at: at, duration: timeline.duration.seconds)
        cursor = timeline.id
        return true
    }

    // MARK: - Keys

    /// As in the Assets tab: Up and Down move the selection (Shift extends
    /// it), Option-Left and Option-Right skim the selected timeline a frame
    /// at a time (ten with Shift), I and O set its range's ends where it is
    /// skimmed, and Escape stops skimming. Return renames, as in the list.
    private func handleKey(_ press: KeyPress, previews: [UUID: TimelinePreview]) -> Bool {
        guard ActivePanel.hasKeys(.browser, activePanel), renamingID == nil else { return false }
        let keyboardID = cursor.flatMap { picked.contains($0) ? $0 : nil } ?? picked.ordered(in: order).first
        let skimmedID = (skim?.target?.item.base as? TimelineStripID)?.timelineID
        switch press.key {
        case .leftArrow, .rightArrow:
            guard press.modifiers.contains(.option), let id = keyboardID,
                  let timeline = project.timeline(id: id), let preview = previews[id]
            else { return false }
            let frames = (press.modifiers.contains(.shift) ? 10 : 1) * (press.key == .leftArrow ? -1 : 1)
            if skimmed(timeline) == nil {
                skim(timeline, preview: preview, at: picked.range?.item == id ? picked.range?.start ?? 0 : 0)
            }
            skim?.step(frames: frames)
            return true
        case "i", "o":
            guard press.modifiers.isEmpty, let id = skimmedID ?? keyboardID, let timeline = project.timeline(id: id) else { return false }
            // Pressed while it plays, they mark the frame on screen.
            skim?.catchUp()
            return setRangeEnd(press.key == "i" ? .start : .end, of: timeline)
        case .escape:
            guard skim?.isActive == true else { return false }
            skim?.end()
            return true
        case .return:
            guard picked.items.count == 1, let id = picked.items.first else { return false }
            renamingID = id
            return true
        default:
            break
        }
        guard press.key == .upArrow || press.key == .downArrow,
              let next = picked.step(press.key == .upArrow ? -1 : 1, from: cursor, extending: press.modifiers.contains(.shift), in: order)
        else { return false }
        cursor = next
        pendingScroll = line(showing: next, goingDown: press.key == .downArrow)
        skim?.end()
        return true
    }

    // MARK: - Times

    /// `seconds` on the nearest frame of the timeline, within it.
    private func snapped(_ seconds: Double, _ timeline: Timeline) -> Double {
        let duration = timeline.duration.seconds
        guard timeline.frameRate > 0 else { return seconds.clamped(between: 0, and: duration) }
        return ((seconds * timeline.frameRate).rounded() / timeline.frameRate).clamped(between: 0, and: duration)
    }

    private func timecode(_ seconds: Double, _ timeline: Timeline) -> String {
        CMTime(seconds: seconds, preferredTimescale: 600).compactTimecode(frameRate: timeline.frameRate)
    }
}

/// A timeline's frame at `time`, fitted into its cell. Unlike a file's,
/// the cell keeps its last picture while a new one is made, so an edit to
/// the timeline doesn't blink its strip to black.
struct TimelineFrame: View {
    let preview: TimelinePreview?
    let time: CMTime
    let height: CGFloat
    /// Off, no picture is made: the one shown stays, or, with none
    /// yet, one already kept for this time is shown.
    var loads = true
    @State private var loaded: NSImage?

    private var key: String {
        "\(preview.map { ObjectIdentifier($0).hashValue } ?? 0)|\(time.value)/\(time.timescale)|\(height)"
    }

    var body: some View {
        ZStack {
            Rectangle().fill(.black)
            // One already kept shows at once, with no wait for the task.
            if let shown = loaded ?? preview?.cachedImage(at: time, height: height) {
                Image(nsImage: shown)
                    .resizable()
                    .scaledToFit()
            }
        }
        .task(id: loads ? key : nil) {
            guard loads, let preview else { return }
            if let cached = preview.cachedImage(at: time, height: height) {
                loaded = cached
                return
            }
            // Not one that arrives after the tile went on to another time.
            guard let image = await preview.image(at: time, height: height), !Task.isCancelled else { return }
            loaded = image
        }
    }
}
