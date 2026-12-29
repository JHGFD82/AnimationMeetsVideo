import AppKit
import CoreMedia
import SwiftUI

/// Clips and sections picked together.
struct TimelinePicks: Equatable {
    var clips: Set<UUID> = []
    var sections: Set<UUID> = []

    func union(_ other: TimelinePicks) -> TimelinePicks {
        TimelinePicks(clips: clips.union(other.clips), sections: sections.union(other.sections))
    }
}

/// A lasso being dragged across the tracks, in window coordinates (the
/// layers' frames are recorded in those, see `TimelineGeometryStore`).
/// Scrolled under it, the tracks take its start along (`TimelineView.place`).
struct LassoDrag: Equatable {
    var start: CGPoint
    var current: CGPoint
    /// What was already picked when it began, kept when Shift was held.
    var kept = TimelinePicks()
    /// What was picked together when it began, which Escape puts back.
    var before = TimelinePicks()
    /// Where it began: the time, the height in the window, and the area,
    /// nil in the sections' lane.
    var startSeconds: Double = 0
    var pressedY: CGFloat = 0
    var startArea: LayerKind?
    /// How far down each area was scrolled then.
    var offsets: [LayerKind: CGFloat] = [:]
    /// Where the pointer is, which may be outside the tracks.
    var pointer = CGPoint.zero

    var rect: CGRect {
        CGRect(
            x: min(start.x, current.x), y: min(start.y, current.y),
            width: abs(start.x - current.x), height: abs(start.y - current.y)
        )
    }

    /// Less than a few points of travel is a click.
    var isClick: Bool { rect.width < 4 && rect.height < 4 }
}

/// Mouse presses and drags in the empty part of the tracks, which no view
/// of the tracks takes, as window coordinates. It only watches: clicks go on
/// to the views around it. Whether a press begins a lasso is for
/// `onDown` to say.
struct LassoMonitor: NSViewRepresentable {
    /// A press at a point; true to follow the drag until the button comes up.
    let onDown: (CGPoint, NSEvent.ModifierFlags) -> Bool
    let onDrag: (CGPoint) -> Void
    let onUp: (CGPoint) -> Void
    /// A right-click, or Control-click, at a point: heard before the
    /// context menu it opens.
    var onSecondaryDown: (CGPoint) -> Void = { _ in }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.onDown = onDown
        view.onDrag = onDrag
        view.onUp = onUp
        view.onSecondaryDown = onSecondaryDown
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.onDown = onDown
        view.onDrag = onDrag
        view.onUp = onUp
        view.onSecondaryDown = onSecondaryDown
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView {
        var onDown: ((CGPoint, NSEvent.ModifierFlags) -> Bool)?
        var onDrag: ((CGPoint) -> Void)?
        var onUp: ((CGPoint) -> Void)?
        var onSecondaryDown: ((CGPoint) -> Void)?
        private var monitor: Any?
        private var following = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addPointerMonitor(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown]) { [weak self] event in
                // Local monitors run on the main thread.
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window, !WindowInputBlock.isBlocked(self),
                  let height = window.contentView?.bounds.height
            else { return }
            // Window coordinates, top left origin, as SwiftUI's global space.
            let point = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
            let local = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .rightMouseDown:
                if bounds.contains(local) { onSecondaryDown?(point) }
            case .leftMouseDown where event.modifierFlags.contains(.control):
                // The Mac's other right-click, which opens the menu too.
                if bounds.contains(local) { onSecondaryDown?(point) }
            case .leftMouseDown:
                following = bounds.contains(local)
                    && onDown?(point, event.modifierFlags.intersection(.deviceIndependentFlagsMask)) == true
            case .leftMouseDragged:
                if following { onDrag?(point) }
            case .leftMouseUp:
                if following { onUp?(point) }
                following = false
            default:
                break
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            following = false
        }

        isolated deinit { stopMonitoring() }
    }
}

// Picking clips and sections with a lasso, deselecting, and what is done with several
// clips at once (see docs/timeline.md, "Selecting several clips").
extension TimelineView {
    /// What the lasso is drawn as, over the tracks.
    var lassoOverlay: some View {
        GeometryReader { proxy in
            if let lasso, !lasso.isClick {
                let origin = proxy.frame(in: .global).origin
                let rect = lasso.rect
                LassoRectangle(size: rect.size)
                    .opacity(lassoFading ? 0 : 1)
                    .offset(x: rect.minX - origin.x, y: rect.minY - origin.y)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where a clip is drawn, in window coordinates, clipped to its area's
    /// visible part and the tracks beside the layer names. With
    /// `includingHandles`, it reaches as far as the trim handles do past
    /// its edges, for telling where a press lands.
    private func frame(of clip: TimelineClip, on layer: TimelineLayer, pixelsPerSecond: CGFloat, includingHandles: Bool = false) -> CGRect? {
        guard let row = geometryStore.layerRows[layer.id], let area = geometryStore.areas[layer.kind] else { return nil }
        let reach = includingHandles ? ClipBlockView.trimHandleWidth / 2 : 0
        let x0 = row.minX + CGFloat(clip.startOffset.seconds) * pixelsPerSecond - reach
        let x1 = row.minX + CGFloat(clip.endOffset.seconds) * pixelsPerSecond + reach
        let tracks = CGRect(x: geometryStore.namesColumn.maxX, y: area.minY, width: max(0, area.maxX - geometryStore.namesColumn.maxX), height: area.height)
        return CGRect(x: x0, y: row.minY, width: max(2, x1 - x0), height: row.height).intersection(tracks)
    }

    /// Whether a window point is on a clip in a layer's row, beside the
    /// layer names.
    private func isOnClip(_ point: CGPoint, pixelsPerSecond: CGFloat) -> Bool {
        guard point.x >= geometryStore.namesColumn.maxX else { return false }
        return timeline.layers.contains { layer in
            guard geometryStore.layerRows[layer.id]?.contains(point) == true else { return false }
            return layer.clips.contains { frame(of: $0, on: layer, pixelsPerSecond: pixelsPerSecond, includingHandles: true)?.contains(point) == true }
        }
    }

    /// A right-click on a clip selects it, as in other editors, before its
    /// menu opens, so the menu is plainly about the clip it was opened on.
    /// One already selected, or picked with others, is left as it is, so
    /// the menu can act on the whole selection.
    private func selectClipForMenu(at point: CGPoint, pixelsPerSecond: CGFloat) {
        guard point.x >= geometryStore.namesColumn.maxX else { return }
        for layer in timeline.layers where geometryStore.layerRows[layer.id]?.contains(point) == true {
            guard let clip = layer.clips.first(where: {
                frame(of: $0, on: layer, pixelsPerSecond: pixelsPerSecond)?.contains(point) == true
            }) else { continue }
            let selected = selection?.timelineClipID == clip.id && selection?.transitionEdge == nil
            if !selected, !groupSelection.contains(clip.id) {
                host.dispatch(.selectClip(layer: layer.id, clip: clip))
            }
            return
        }
    }

    /// The part of `region` up and down that a lasso covers, in window
    /// coordinates, with what has been scrolled out of it since the lasso
    /// began (`scrolled`); nil where it doesn't reach.
    static func lassoReach(
        in region: CGRect, from pressedY: CGFloat, to pointerY: CGFloat, scrolled: CGFloat = 0
    ) -> ClosedRange<CGFloat>? {
        guard min(pressedY, pointerY) < region.maxY, max(pressedY, pointerY) > region.minY else { return nil }
        let start = pressedY.clamped(between: region.minY, and: region.maxY) - scrolled
        let end = pointerY.clamped(between: region.minY, and: region.maxY)
        return min(start, end)...max(start, end)
    }

    private func reach(of drag: LassoDrag, in kind: LayerKind) -> ClosedRange<CGFloat>? {
        guard let area = geometryStore.areas[kind] else { return nil }
        let scrolled = autoScroll.offset(of: kind) - (drag.offsets[kind] ?? 0)
        return Self.lassoReach(in: area, from: drag.pressedY, to: drag.pointer.y, scrolled: scrolled)
    }

    /// The clips and sections a lasso covers.
    private func lassoHits(_ drag: LassoDrag) -> TimelinePicks {
        let viewport = currentViewport
        let zero = geometryStore.namesColumn.maxX + viewport.x(atSeconds: 0)
        // Not the drawn rectangle, which stops at the edge of the tracks:
        // what was covered stays so once scrolled out of view.
        let start = geometryStore.namesColumn.maxX + viewport.x(atSeconds: drag.startSeconds)
        let left = min(start, drag.current.x), right = max(start, drag.current.x)
        func isCovered(_ start: CMTime, _ end: CMTime) -> Bool {
            let x0 = zero + CGFloat(start.seconds) * viewport.pixelsPerSecond
            let x1 = max(x0 + 2, zero + CGFloat(end.seconds) * viewport.pixelsPerSecond)
            return x0 < right && x1 > left
        }
        var hits = TimelinePicks()
        let lane = geometryStore.sectionLane
        if lane.height > 0, Self.lassoReach(in: lane, from: drag.pressedY, to: drag.pointer.y) != nil {
            hits.sections = Set(timeline.sections.filter { isCovered($0.start, $0.end) }.map(\.id))
        }
        let reaches = Dictionary(uniqueKeysWithValues: LayerKind.allCases.map { ($0, reach(of: drag, in: $0)) })
        for layer in timeline.layers {
            guard let row = geometryStore.layerRows[layer.id], let reach = reaches[layer.kind] ?? nil,
                  row.minY < reach.upperBound, row.maxY > reach.lowerBound
            else { continue }
            hits.clips.formUnion(layer.clips.lazy.filter { isCovered($0.startOffset, $0.endOffset) }.map(\.id))
        }
        return hits
    }

    /// Begins a lasso with a press at `point`.
    private func beginLasso(at point: CGPoint, flags: NSEvent.ModifierFlags) {
        lassoFading = false
        lasso = LassoDrag(
            start: point, current: point,
            kept: SelectClick.lassoAdds(flags) ? TimelinePicks(clips: groupSelectionIncludingClip, sections: pickedSections.items) : TimelinePicks(),
            before: TimelinePicks(clips: groupSelection, sections: pickedSections.items),
            startSeconds: currentViewport.seconds(atX: point.x - geometryStore.namesColumn.maxX), pressedY: point.y,
            startArea: geometryStore.areas.first { $0.value.contains(point) }?.key,
            offsets: Dictionary(uniqueKeysWithValues: LayerKind.allCases.map { ($0, autoScroll.offset(of: $0)) }),
            pointer: point
        )
        autoScroll.begin()
        _ = lassoEscape.follow(onEscape: cancelLasso)
    }

    /// Puts a lasso where its start has been scrolled to, no further than
    /// the tracks show, and its other corner under the pointer.
    private func place(_ drag: inout LassoDrag) {
        let left = geometryStore.namesColumn.maxX, right = left + viewportModel.trackAreaWidth
        let lane = geometryStore.sectionLane, areas = geometryStore.areasFrame
        drag.start.x = (left + currentViewport.x(atSeconds: drag.startSeconds)).clamped(between: left, and: max(left, right))
        drag.start.y = drag.pressedY
        if let kind = drag.startArea, let area = geometryStore.areas[kind] {
            drag.start.y = (drag.pressedY - autoScroll.offset(of: kind) + (drag.offsets[kind] ?? 0)).clamped(between: area.minY, and: area.maxY)
        }
        drag.current.x = drag.pointer.x.clamped(between: left, and: max(left, right))
        drag.current.y = drag.pointer.y.clamped(between: lane.height > 0 ? lane.minY : areas.minY, and: areas.maxY)
    }

    /// The lasso reaches to `pointer`, or with none, the tracks moved under
    /// it: picks what it covers, and scrolls at the edges of the tracks for
    /// as long as there is more past them.
    private func followLasso(to pointer: CGPoint? = nil) {
        guard var drag = lasso, !lassoFading else { return }
        if let pointer { drag.pointer = pointer }
        place(&drag)
        if lasso != drag { lasso = drag }
        guard !drag.isClick else { return }
        let picks = lassoHits(drag).union(drag.kept)
        if groupSelection != picks.clips { groupSelection = picks.clips }
        if pickedSections.items != picks.sections { pickedSections.set(picks.sections) }
        guard pointer != nil else { return }
        autoScroll.track(pointerX: drag.pointer.x, from: {
            geometryStore.namesColumn.maxX + currentViewport.x(atSeconds: drag.startSeconds)
        }) { followLasso() }
        // The area under the pointer, or the nearest it has reached.
        func distance(_ kind: LayerKind) -> CGFloat {
            guard let area = geometryStore.areas[kind] else { return .infinity }
            return max(area.minY - drag.pointer.y, drag.pointer.y - area.maxY, 0)
        }
        let nearest = shownAreaLayout.shown.filter { reach(of: drag, in: $0) != nil }.min { distance($0) < distance($1) }
        autoScroll.trackLasso(in: nearest, toward: drag.pointer.y < drag.pressedY ? .top : .bottom) { followLasso() }
    }

    /// Stops the scrolling at the edges a lasso set off.
    private func endLassoScroll() {
        autoScroll.end()
        for scroller in areaScrollers.values {
            scroller.end()
            scroller.onScroll = nil
        }
    }

    /// Watches for a press in empty track space or beside the tracks, which
    /// begins a lasso, and follows it. A click in the tracks, or on a clip,
    /// also moves the playhead to where it was, as in Final Cut; drags don't.
    func lassoMonitor(viewport: TimelineViewport) -> LassoMonitor {
        let pixelsPerSecond = viewport.pixelsPerSecond
        return LassoMonitor(
            onDown: { point, flags in
                let placesPlayhead = tool != .blade && flags.isDisjoint(with: [.command, .control, .shift])
                autoScroll.pressed()
                emptyClick = nil
                let empty = geometryStore.emptySpace(at: point, of: timeline, viewport: viewport)
                // Only the Arrow lassos; a click lets go of what is
                // selected with any tool.
                if let empty {
                    playheadClick = empty == .tracks && placesPlayhead ? point : nil
                    if tool == .arrow, empty != .titleBar { beginLasso(at: point, flags: flags) } else { emptyClick = point }
                    return true
                }
                guard placesPlayhead, isOnClip(point, pixelsPerSecond: pixelsPerSecond) else { return false }
                playheadClick = point
                return true
            },
            onDrag: { point in
                // Past where a clip begins to move, it is a drag.
                if let start = playheadClick, hypot(point.x - start.x, point.y - start.y) >= 3 { playheadClick = nil }
                if let start = emptyClick, hypot(point.x - start.x, point.y - start.y) >= 3 { emptyClick = nil }
                followLasso(to: point)
            },
            onUp: { point in
                // Once let go, the rectangle stays where it was while it
                // fades, so this is the last it is placed.
                if lasso != nil {
                    followLasso(to: point)
                    endLassoScroll()
                }
                lassoEscape.end()
                if let start = playheadClick {
                    playheadClick = nil
                    if hypot(point.x - start.x, point.y - start.y) < 3 {
                        scrub(atX: start.x - geometryStore.namesColumn.maxX, in: viewport)
                    }
                }
                if emptyClick != nil {
                    emptyClick = nil
                    clearSelection()
                }
                guard let drag = lasso else { return }
                if drag.isClick {
                    lasso = nil
                    clearSelection()
                    return
                }
                // The rectangle fades rather than vanishing.
                fadeLasso()
                let picks = lassoHits(drag).union(drag.kept)
                pick(picks.clips, sections: SelectionSet(picks.sections))
            },
            onSecondaryDown: { point in selectClipForMenu(at: point, pixelsPerSecond: pixelsPerSecond) }
        )
    }

    /// Escape during a lasso: it is gone, and what was picked before it is
    /// picked again. The rest of the drag finds no lasso to follow.
    private func cancelLasso() {
        guard let drag = lasso else { return }
        lasso = nil
        playheadClick = nil
        endLassoScroll()
        groupSelection = drag.before.clips
        pickedSections.set(drag.before.sections)
    }

    /// Lets the lasso go: its rectangle fades, then it is gone.
    private func fadeLasso() {
        guard let released = lasso else { return }
        withAnimation(Design.Motion.respecting(Design.Motion.fade)) { lassoFading = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            if lasso == released {
                lasso = nil
                lassoFading = false
            }
        }
    }

    /// The clips picked with a lasso, and the clip selected on its own if
    /// there is one, for a lasso that adds to them.
    private var groupSelectionIncludingClip: Set<UUID> {
        var ids = groupSelection
        if let selection, selection.timelineID == timelineID, selection.transitionEdge == nil { ids.insert(selection.timelineClipID) }
        return ids
    }

    /// Selects `ids` and `sections` together: no one clip is selected for
    /// the panels.
    func pickTogether(_ ids: Set<UUID>, sections: SelectionSet<UUID> = SelectionSet()) {
        groupSelection = ids
        selectedLayerID = nil
        pickedSections = sections
        host.dispatch(.selectLayer)
    }

    /// Adds a clip to the clips picked together, or takes it out; a clip
    /// selected on its own joins them. Command-click, and VoiceOver's "Add
    /// to selection". One left is selected as a clip is.
    func toggleInGroup(_ id: UUID) {
        var ids = groupSelectionIncludingClip
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        selectionAnchor = id
        pick(ids, sections: pickedSections)
    }

    /// Command-click on a section adds it to what is picked, clips too, or
    /// takes it out; Shift-click picks the sections from the one last
    /// clicked to it, in place of what was picked.
    func clickSection(_ id: UUID, _ click: SelectClick) {
        var sections = pickedSections
        sections.click(id, click, in: timeline.sections.map(\.id))
        pick(click == .toggle ? groupSelectionIncludingClip : [], sections: sections)
    }

    /// The sections picked that are still there.
    var pickedSectionIDs: Set<UUID> {
        pickedSections.isEmpty ? [] : pickedSections.items.intersection(timeline.sections.map(\.id))
    }

    /// What an action on a section acts on: the sections picked with it, or
    /// the section alone.
    func sectionsActedOn(_ id: UUID) -> Set<UUID> {
        pickedSections.contains(id) ? pickedSectionIDs : [id]
    }

    /// Shift-click: the clips from the one last clicked to this one (see
    /// `Timeline.clipRange`), in place of what was picked, as in the
    /// browser. The one last clicked stays where the next Shift-click
    /// extends from. With nothing clicked before, the clip alone.
    func selectRange(to id: UUID) {
        guard let anchor = selectionAnchor, timeline.layers.contains(where: { $0.clips.contains { $0.id == anchor } }) else {
            return pick([id])
        }
        pick(timeline.clipRange(from: anchor, to: id))
        selectionAnchor = anchor
    }

    /// Selects `ids` and `sections`: none is nothing, one clip alone is
    /// selected as a clip, more, or any with a section, are picked together.
    func pick(_ ids: Set<UUID>, sections: SelectionSet<UUID> = SelectionSet()) {
        if !sections.isEmpty {
            pickTogether(ids, sections: sections)
        } else if ids.count == 1, let id = ids.first, let found = project.clipAndLayer(id, in: timelineID) {
            groupSelection = []
            selectedLayerID = nil
            pickedSections.clear()
            host.dispatch(.selectClip(layer: found.layer.id, clip: found.clip))
        } else if ids.isEmpty {
            clearSelection()
        } else {
            pickTogether(ids)
        }
    }

    /// Where the clips picked together would land dragged `delta` by one
    /// on `layerID`: whole frames, none before zero, and as many layers up
    /// or down as from that layer to the one under `pointer` (window
    /// coordinates), if it is of the same sort, or past the last of those
    /// onto a new one. Nil keeps their layers.
    func resolveGroupMove(_ delta: CMTime, from layerID: UUID, pointer: CGPoint?) -> GroupMovePreview {
        guard !timeline.isOnePicture else { return GroupMovePreview(delta: .zero) }
        let live = host.readProject()
        let copying = NSEvent.modifierFlags.contains(.option)
        /// Clear of the clips tied to the music, which stay where they are.
        func landing(across shift: LayerShift?) -> CMTime? {
            live.groupMoveDelta(
                groupSelection, sections: copying ? [] : pickedSectionIDs, in: timelineID, toward: delta, across: shift, copying: copying
            )
        }
        var move = resolveGroupShift(from: layerID, pointer: pointer, in: live, delta: landing(across: nil) ?? .zero)
        guard let shift = move.shift else { return move }
        // Without room on the layers they were taken to, they keep theirs.
        guard let delta = landing(across: shift) else {
            return GroupMovePreview(delta: move.delta, edge: move.edge)
        }
        move.delta = delta
        return move
    }

    private func resolveGroupShift(from layerID: UUID, pointer: CGPoint?, in live: EditingProject, delta: CMTime) -> GroupMovePreview {
        let move = GroupMovePreview(delta: delta)
        guard let pointer, let timeline = live.timeline(id: timelineID) else { return move }
        guard let under = otherLayer(at: pointer, than: layerID) else {
            let kind = timeline.layer(id: layerID)?.kind
            return resolveGroupMove(move, from: layerID, past: edgePassed(at: pointer, by: { $0 == kind }), in: timeline)
        }
        guard let shift = timeline.layerShift(of: groupSelection, from: layerID, onto: under.id) else { return move }
        return shifted(move, by: shift, from: layerID, in: timeline)
    }

    /// The same with the pointer past an edge of the layers: they go as far
    /// that way as there are layers while it holds, and one more once it
    /// gives. Past another area's, they stay on their layers.
    private func resolveGroupMove(
        _ move: GroupMovePreview, from layerID: UUID, past: (edges: LayerEdges, end: LayerEnd, distance: CGFloat, give: CGFloat)?,
        in timeline: Timeline
    ) -> GroupMovePreview {
        guard let past, let kind = timeline.layer(id: layerID)?.kind, past.edges.kind == kind else { return move }
        let copying = NSEvent.modifierFlags.contains(.option)
        let onto = timeline.layerShift(of: groupSelection, with: layerID, past: past.end, copying: copying)
        let pull = LayerEdgePull(
            place: NewLayerPlace(kind: kind, end: past.end), distance: past.distance, give: past.give, room: past.edges.room,
            givesWay: onto != nil
        )
        var move = move
        move.edge = pull
        let furthest = past.end == .top ? -timeline.layers.count : timeline.layers.count
        guard let shift = pull.isOpen ? onto : timeline.layerShift(of: groupSelection, with: layerID, by: furthest) else { return move }
        return shifted(move, by: shift, from: layerID, in: timeline, edges: past.edges)
    }

    /// `move` with the clips `shift` takes to other layers drawn on their
    /// rows, or where the row of a new one will be.
    private func shifted(
        _ move: GroupMovePreview, by shift: LayerShift, from layerID: UUID, in timeline: Timeline, edges: LayerEdges? = nil
    ) -> GroupMovePreview {
        var move = move
        let newLayerID = UUID()
        let grown = timeline.withNewLayer(for: shift, id: newLayerID)
        move.shift = shift
        let rows = geometryStore.layerRows
        for (from, to) in grown.layerTargets(of: groupSelection, shiftedBy: shift) {
            guard let fromRow = rows[from] else { continue }
            if to == newLayerID, let end = shift.newLayerAt, let edges {
                // The same at each step of the drag, unlike the ID, which
                // the layer made won't have.
                move.targets[from] = .init(layerID: from, offsetY: edges.newRowOffset(at: end, from: fromRow, in: shift.kind))
            } else if let toRow = rows[to] {
                move.targets[from] = .init(layerID: to, offsetY: toRow.minY - fromRow.minY)
            }
        }
        move.target = move.targets[layerID]
        return move
    }

    /// Moves the clips and sections picked by `delta`, each clip on its own
    /// layer, or across layers with `shift`. False when nothing moved.
    func moveGroup(by delta: CMTime, across shift: LayerShift? = nil) -> Bool {
        let ids = groupSelection, sections = pickedSectionIDs
        var moved = false
        host.dispatch(.editProject { moved = $0.moveClips(ids, sections: sections, in: timelineID, by: delta, across: shift) })
        if moved, shift?.newLayerAt != nil { layerEdge.layerWasMade() }
        return moved
    }

    /// Copies of the clips picked together, `delta` later and across
    /// layers with `shift`, which are picked together in their place: an
    /// Option-drag of them. The clips themselves stay.
    func copyGroup(by delta: CMTime, across shift: LayerShift? = nil) {
        let ids = groupSelection
        var copies: [(layerID: UUID, clipID: UUID)] = []
        host.dispatch(.editProject { copies = $0.copyClips(ids, in: timelineID, by: delta, across: shift) })
        guard !copies.isEmpty else { return RefusalNotice.shared.tellUnlessJustTold(RefusalReason.paste) }
        if shift?.newLayerAt != nil { layerEdge.layerWasMade() }
        pick(Set(copies.map(\.clipID)))
    }

    /// Moves the selected clips a layer up (-1) or down (1): ⌥↑ and ⌥↓, as
    /// in Premiere. False with none selected.
    func moveSelectionAcrossLayers(by layers: Int) -> Bool {
        var ids = groupSelection
        if ids.isEmpty, let selection, selection.timelineID == timelineID { ids = [selection.timelineClipID] }
        guard !ids.isEmpty else { return false }
        moveAcrossLayers(ids, by: layers)
        return true
    }

    /// Moves clips `layers` layers down together (up when negative),
    /// keeping their times, the keyboard's and VoiceOver's way to drag them
    /// there. The topmost sort of layer holding any of them moves, as the
    /// one being dragged would. Past the last layer that way they get a new
    /// one; says so when that would change nothing.
    func moveAcrossLayers(_ ids: Set<UUID>, by layers: Int) {
        guard let timeline = host.readProject().timeline(id: timelineID),
              let top = timeline.layers.first(where: { $0.clips.contains { ids.contains($0.id) } })
        else { return }
        // Each clip of a pattern of one frame has a layer to itself, which
        // moves with it.
        if timeline.isOnePicture { return host.dispatch(.moveLayer(top.id, layers)) }
        let end: LayerEnd = layers < 0 ? .top : .bottom
        guard let shift = timeline.layerShift(of: ids, with: top.id, by: layers) ?? timeline.layerShift(of: ids, with: top.id, past: end) else {
            return RefusalNotice.shared.tell(
                top.isAdjustment && end == .bottom
                    ? "An adjustment clip gets no new layer at the bottom, where it would have nothing to adjust."
                    : "Nothing else is on the \(end == .top ? "top" : "bottom") layer, so a new one would change nothing."
            )
        }
        // One alone goes as a drag of it does, which keeps it selected.
        let project = host.readProject()
        guard project.groupMoveDelta(ids, in: timelineID, toward: .zero, across: shift) != nil else {
            return RefusalNotice.shared.tell("There's no room on that layer: the clips there are tied to the music and stay where they are.")
        }
        if ids.count == 1, let id = ids.first, let clip = top.clips.first(id: id) {
            guard shift.newLayerAt == nil else {
                return host.dispatch(.moveClipToNewLayer(
                    layer: top.id, clip: id, at: NewLayerPlace(kind: top.kind, end: end), start: clip.startOffset
                ))
            }
            guard let target = timeline.layerTargets(of: ids, shiftedBy: shift)[top.id] else { return }
            host.dispatch(.moveClip(layer: top.id, clip: id, toLayer: target, start: clip.startOffset))
        } else {
            host.dispatch(.editProject { $0.moveClips(ids, in: timelineID, by: .zero, across: shift) })
        }
    }

    /// Selects every clip of the timeline together (⌘A, and the Edit menu's
    /// Select All, which may have been made before the last edit).
    func selectAllClips() -> Bool {
        let ids = Set((host.readProject().timeline(id: timelineID) ?? timeline).layers.flatMap(\.clips).map(\.id))
        guard !ids.isEmpty else { return false }
        pickTogether(ids)
        return true
    }

    /// Nothing selected: no clip, no clips picked together, no layer, no
    /// section, not the loop region. A click in empty space does this
    /// (`TimelineGeometryStore.EmptySpace`), and Escape.
    func clearSelection() {
        groupSelection = []
        selectedLayerID = nil
        pickedSections.clear()
        isLoopSelected = false
        editPoint = nil
        host.dispatch(.selectLayer)
    }

    /// Whether anything is selected in this timeline for `clearSelection`
    /// to let go of.
    var hasAnythingSelected: Bool {
        isLoopSelected || editPoint != nil || hasOtherThanLoopSelected
    }

    /// Whether a clip, clips, a layer or sections are selected: what
    /// selecting lets go of the loop region.
    var hasOtherThanLoopSelected: Bool {
        !groupSelection.isEmpty || selectedLayerID != nil || !pickedSections.isEmpty || selection?.timelineID == timelineID
    }

    // MARK: Several clips at once

    /// What an action on a clip acts on: the clips picked with it, or the
    /// clip alone.
    func clipsActedOn(_ clipID: UUID) -> Set<UUID> {
        groupSelection.contains(clipID) ? groupSelection : [clipID]
    }

    /// Detaches the sound of those of the clips that have it, layer by
    /// layer, as one edit.
    func detachAudio(of ids: Set<UUID>) {
        host.dispatch(.editProject { project in
            for layer in project.timeline(id: timelineID)?.layers ?? [] {
                let picked = Set(layer.clips.filter { ids.contains($0.id) && project.canDetachAudio($0) }.map(\.id))
                if !picked.isEmpty { project.detachAudio(of: picked, in: timelineID, layer: layer.id) }
            }
        })
    }

    /// Cut, copy, duplicate and the rest, for the clips picked together.
    func groupClipboard(_ command: ClipboardCommand) {
        let ids = groupSelection
        switch command {
        case .copy, .cut:
            guard let group = host.readProject().clipGroup(ids, in: timelineID) else { return }
            EditorClipboard.shared.copy(group: group)
            if command == .cut { deleteGroup() }
        case .paste, .pasteAsNewPattern:
            pasteGroup(asNewPatterns: command == .pasteAsNewPattern)
        case .duplicate:
            var copies: [(layerID: UUID, clipID: UUID)] = []
            host.dispatch(.editProject { copies = $0.duplicateClips(ids, in: timelineID) })
            if !copies.isEmpty { groupSelection = Set(copies.map(\.clipID)) }
        case .nest:
            nest(ids)
        case .newPattern(let hidingOriginals):
            makePattern(from: ids, hidingOriginals: hidingOriginals)
        case .delete:
            deletePicked()
        }
    }

    /// Pastes the clips copied together at the playhead, picked together
    /// again, and leaves the playhead at their end.
    func pasteGroup(asNewPatterns: Bool = false) {
        let before = host.readProject()
        guard let copied = EditorClipboard.shared.group, let group = asNewPatterns ? copied.asNewPatterns(in: before) : copied else { return }
        var placed: [(layerID: UUID, clipID: UUID)] = []
        host.dispatch(.editProject { placed = $0.paste(group, in: timelineID, at: playheadTime) })
        guard !placed.isEmpty else { return RefusalNotice.shared.tellUnlessJustTold(RefusalReason.paste) }
        pickTogether(Set(placed.map(\.clipID)))
        parkPlayhead(at: CMTimeAdd(playheadTime, CMTimeSubtract(group.end, group.start)))
        if let note = before.differenceNote(pasting: group.bundles) { RefusalNotice.shared.tell(note) }
    }

    /// The clips and sections picked, deleted as one step.
    func deletePicked() {
        let ids = groupSelection, sections = pickedSectionIDs
        host.dispatch(.editProject { project in
            if !ids.isEmpty { project.deleteClips(ids, in: timelineID) }
            project.deleteSections(sections, in: timelineID)
        })
        groupSelection = []
        pickedSections.clear()
    }

    /// The clips picked, cut: sections aren't copied, so they stay.
    private func deleteGroup() {
        let ids = groupSelection
        host.dispatch(.editProject { $0.deleteClips(ids, in: timelineID) })
        groupSelection = []
    }

    /// Makes a pattern of copies of the clips, open in its designer. Those
    /// kept here stay, turned off with `hidingOriginals`.
    func makePattern(from ids: Set<UUID>, hidingOriginals: Bool) {
        patternDesign?.makeNew(from: ids, in: timelineID, hidingOriginals: hidingOriginals)
    }

    /// Puts the clips in a timeline of their own, which takes their place
    /// as one clip, selected.
    func nest(_ ids: Set<UUID>) {
        var nested: (timelineID: UUID, layerID: UUID, clipID: UUID)?
        host.dispatch(.editProject { project in
            nested = project.nestClips(ids, in: timelineID, named: project.newNestedTimelineName())
        })
        guard let nested else {
            return RefusalNotice.shared.tellUnlessJustTold("Those clips couldn't be put in a timeline of their own.")
        }
        groupSelection = []
        if let clip = host.readProject().clipAndLayer(nested.clipID, in: timelineID)?.clip {
            selectedLayerID = nil
            pickedSections.clear()
            host.dispatch(.selectClip(layer: nested.layerID, clip: clip))
        }
    }
}

extension EditingProject {
    /// "Nested 1", "Nested 2" and so on: the first not in use.
    func newNestedTimelineName() -> String {
        let names = Set(timelines.map(\.name))
        var number = 1
        while names.contains("Nested \(number)") { number += 1 }
        return "Nested \(number)"
    }
}
