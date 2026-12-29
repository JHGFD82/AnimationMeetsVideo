import CoreMedia
import SwiftUI

// Dragging layers to reorder them, and clips across layers.
extension TimelineView {
    /// Where a layer dragged by `dy` would go among the layers of its
    /// area (`blocks`, laid out): the number of others whose middle is
    /// above its middle.
    func dropPosition(forLayer id: UUID, dy: CGFloat, among blocks: [LayerBlock]) -> Int? {
        guard let from = blocks.first(where: { $0.id == id }) else { return nil }
        let middle = from.top + from.height / 2 + dy
        return blocks.filter { $0.id != id && $0.top + $0.height / 2 < middle }.count
    }

    /// A line where a layer dragged in this area (`blocks`) will land.
    @ViewBuilder
    func layerDropIndicator(_ blocks: [LayerBlock]) -> some View {
        if let drag = layerDrag, let position = dropPosition(forLayer: drag.id, dy: drag.dy, among: blocks) {
            let others = blocks.filter { $0.id != drag.id }
            let y = position < others.count ? others[position].top : blocks.last?.bottom ?? 0
            InsertionLine()
                .offset(y: y - 3.5)
        }
    }

    /// The scrolling of the area of `kind`.
    func areaScroller(_ kind: LayerKind) -> EdgeAutoScroll {
        areaScrollers[kind] ?? EdgeAutoScroll()
    }

    /// A layer's header dragged `dy` from where it started. Near the top
    /// or bottom of its area the area scrolls, and what it has scrolled
    /// counts toward the drag. Option shows the copy pointer.
    func dragLayer(_ layer: TimelineLayer, by dy: CGFloat) {
        let scroller = areaScroller(layer.kind)
        if layerDrag?.id != layer.id { scroller.begin() }
        layerDrag = (layer.id, dy + scroller.scrolled)
        CopyDragCursor.update()
        autoScroll.trackVertically(in: layer.kind) { layerDrag = (layer.id, dy + scroller.scrolled) }
    }

    /// Drops a dragged layer where the line shows, or with Option a copy
    /// of it there, the layer itself staying put.
    func endLayerDrag(_ id: UUID, dy: CGFloat) {
        let copying = CopyDragCursor.update()
        CopyDragCursor.end()
        if let kind = timeline.layer(id: id)?.kind, let position = dropPosition(forLayer: id, dy: dy, among: blocks(for: kind)) {
            if copying {
                // The place counts the layers left in, the original among
                // them, which is above the line when dragged down.
                host.dispatch(.editProject { $0.duplicateLayer(id, in: timelineID, toPositionInKind: position + (dy > 0 ? 1 : 0)) })
            } else if position != areaLayers(kind).firstIndex(id: id) {
                host.dispatch(.moveLayerTo(id, position))
            }
        }
        layerDrag = nil
    }

    /// Escape during a layer's drag: the layers stay as they are, and the
    /// area stops scrolling for it.
    func cancelLayerDrag(_ kind: LayerKind) {
        let scroller = areaScroller(kind)
        scroller.onScroll = nil
        scroller.end()
        CopyDragCursor.end()
        layerDrag = nil
    }

    /// Where a clip dragged with the pointer at `pointer` (window
    /// coordinates) and asked to start at `start` lands: on the layer
    /// under the pointer when that layer can take it, otherwise on its own
    /// layer. Layers are found by where they are on screen, since each
    /// area scrolls on its own.
    func resolveMove(_ clip: TimelineClip, from layerID: UUID, pointer: CGPoint, to start: CMTime) -> ClipMovePreview? {
        // Where the clips are now, not as the row that asked was drawn: a
        // row isn't drawn again when the clips of other layers move.
        let live = host.readProject()
        func liveLayer(_ layer: TimelineLayer) -> TimelineLayer { live.timeline(id: timelineID)?.layer(id: layer.id) ?? layer }
        let rows = geometryStore.layerRows
        guard let fromRow = rows[layerID], let fromLayer = timeline.layer(id: layerID) else { return nil }
        // Over the layer names: onto a new layer, keeping its time.
        let column = geometryStore.namesColumn
        if column.contains(pointer) {
            let hover = NewLayerHover(audio: project.isAudioOnly(clip), pointerY: pointer.y, in: column)
            return ClipMovePreview(start: clip.startOffset, layerID: nil, offsetY: 0, newLayer: hover.hovered.map { NewLayerPlace(kind: $0) })
        }
        // In a pattern of one frame a clip has only its place among the
        // layers to change, and each its own layer: beside another it would
        // give the pattern a second frame.
        let start = timeline.isOnePicture ? clip.startOffset : start
        let under = otherLayer(at: pointer, than: layerID)
        if timeline.isOnePicture, let under, !liveLayer(under).clips.isEmpty {
            return ClipMovePreview(start: start, layerID: nil, offsetY: 0)
        }
        let target = under
        let copying = NSEvent.modifierFlags.contains(.option)
        if let target, let landed = live.resolvedMove(ofMoving: clip.id, in: timelineID, layer: layerID, onto: target.id, to: start),
           let targetRow = rows[target.id] {
            return ClipMovePreview(
                start: landed.start, layerID: target.id, offsetY: targetRow.minY - fromRow.minY,
                pushed: pushed(on: liveLayer(target), by: landed, excluding: clip.id)
            )
        }
        // Past the layers of an area that takes it, its own or another:
        // their edge holds the clip for half a row, then gives way to a new
        // layer there, where it was dragged to. This is also how detached
        // sound goes from the Sound area to Music.
        if target == nil, let timeline = live.timeline(id: timelineID), let past = edgePassed(at: pointer, by: { project.layerKind($0, accepts: clip) }) {
            return resolveMove(clip, from: fromLayer, row: fromRow, past: past, in: timeline, of: live, to: start)
        }
        if let landed = live.resolvedMove(ofMoving: clip.id, in: timelineID, layer: layerID, to: start, copying: copying) {
            return ClipMovePreview(start: landed.start, layerID: nil, offsetY: 0, pushed: pushed(on: liveLayer(fromLayer), by: landed, excluding: clip.id))
        }
        // No room for a copy beside clips tied to the music: on a new layer,
        // when it was dropped.
        guard copying, let landed = live.insertion(
            lasting: clip.placedDuration, frameLocked: live.isFrameLocked(clip), among: [], in: timeline, at: start
        ) else { return nil }
        return ClipMovePreview(start: landed.start, layerID: nil, offsetY: 0, newLayer: NewLayerPlace(kind: fromLayer.kind))
    }

    /// Where a clip held past the edge of an area's layers lands: on the
    /// layer at that edge while it holds, and on a new one once it gives.
    private func resolveMove(
        _ clip: TimelineClip, from fromLayer: TimelineLayer, row fromRow: CGRect,
        past: (edges: LayerEdges, end: LayerEnd, distance: CGFloat, give: CGFloat),
        in timeline: Timeline, of live: EditingProject, to start: CMTime
    ) -> ClipMovePreview? {
        let edges = past.edges
        let place = NewLayerPlace(kind: edges.kind, end: past.end)
        let pull = LayerEdgePull(
            place: place, distance: past.distance, give: past.give, room: edges.room,
            givesWay: timeline.gainsLayer(at: place, movingClips: [clip.id], copying: NSEvent.modifierFlags.contains(.option))
        )
        if pull.isOpen, let landed = live.insertion(
            lasting: clip.placedDuration, frameLocked: live.isFrameLocked(clip), among: [], in: timeline, at: start,
            earliest: place.kind == .music ? CMTimeMinimum(.zero, clip.startOffset) : .zero
        ) {
            return ClipMovePreview(
                start: landed.start, layerID: nil, offsetY: edges.newRowOffset(at: past.end, from: fromRow, in: fromLayer.kind),
                newLayer: place, newLayerHasRow: true, edge: pull
            )
        }
        let lanes = timeline.layers.filter { $0.kind == place.kind }
        if let outer = past.end == .top ? lanes.first : lanes.last, let outerRow = geometryStore.layerRows[outer.id],
           let landed = live.resolvedMove(ofMoving: clip.id, in: timelineID, layer: fromLayer.id, onto: outer.id, to: start) {
            // The layers part from the top edge as it stretches, and take
            // their clips along: going the other way, this one stays put.
            let pulled = past.end == .bottom || fromLayer.kind == place.kind ? pull.offset : 0
            return ClipMovePreview(
                start: landed.start, layerID: outer.id == fromLayer.id ? nil : outer.id, offsetY: outerRow.minY - fromRow.minY,
                pushed: pushed(on: outer, by: landed, excluding: clip.id), edge: pull, pulled: pulled
            )
        }
        // That layer doesn't take it (an adjustment layer, or one without
        // room): its own.
        return live.resolvedMove(ofMoving: clip.id, in: timelineID, layer: fromLayer.id, to: start).map {
            ClipMovePreview(
                start: $0.start, layerID: nil, offsetY: 0,
                pushed: pushed(on: timeline.layer(id: fromLayer.id) ?? fromLayer, by: $0, excluding: clip.id), edge: pull
            )
        }
    }

    /// The layer whose row is under `pointer` (window coordinates); nil off
    /// the rows, or over `layerID`'s own.
    func otherLayer(at pointer: CGPoint, than layerID: UUID) -> TimelineLayer? {
        timeline.layers.first { layer in
            guard layer.id != layerID, let row = geometryStore.layerRows[layer.id],
                  // A row scrolled out of its area's view isn't under the pointer.
                  geometryStore.areas[layer.kind]?.contains(pointer) == true
            else {
                return false
            }
            return pointer.y >= row.minY && pointer.y < row.maxY
        }
    }

    /// The area whose layers `pointer` is past the first or last of, of
    /// those that take what is dragged, and how far; nil over layers, or off
    /// the areas. The title bar under an area is past its last layer too,
    /// unless it is past the first of its own.
    func edgePassed(
        at pointer: CGPoint, by takes: (LayerKind) -> Bool
    ) -> (edges: LayerEdges, end: LayerEnd, distance: CGFloat, give: CGFloat)? {
        let areas = shownAreaLayout.shown.enumerated().compactMap { index, kind -> LayerEdges? in
            guard takes(kind), let area = geometryStore.areas[kind], let layers = geometryStore.layers[kind] else { return nil }
            return LayerEdges(
                kind: kind, area: area, layers: layers, lifted: layerEdge.lift(of: kind, rowHeight: newLayerHeight(kind)),
                // Over the first area is the ruler, which takes no clips.
                roomAbove: AreaTitleBar.height + (index == 0 ? rulerHeight * 2 : 0),
                rowHeight: newLayerHeight(kind)
            )
        }
        for roomBelow in [0, AreaTitleBar.height] {
            for edges in areas {
                if let past = edges.passed(by: pointer, roomBelow: roomBelow) { return (edges, past.end, past.distance, past.give) }
            }
        }
        return nil
    }

    /// How tall a layer made in the area of `kind` will be.
    func newLayerHeight(_ kind: LayerKind) -> CGFloat {
        shownAreaLayout.layerHeight(kind) + separatorHeight
    }

    /// When what is dropped `x` along an area's title bar begins, on a new
    /// layer above its others: at the time it is over, or on the names at
    /// the playhead.
    func timeAboveLayers(_ x: CGFloat, _ viewport: TimelineViewport) -> CMTime {
        let overTracks = x - labelColumnWidth
        return overTracks < 0 ? playheadTime : CMTime(seconds: max(0, viewport.seconds(atX: overTracks)), preferredTimescale: 600)
    }

    /// Shows what a clip drag from `layerID` will do, or stops with nil.
    func showMovePreview(_ preview: ClipMovePreview?, from layerID: UUID) {
        layerEdge.show(preview?.edge)
        let hover = preview.flatMap { $0.newLayerHasRow ? nil : $0.newLayer.map { NewLayerHover(hovering: $0.kind) } }
        if hover != newLayerHover { newLayerHover = hover }
        let next = preview.flatMap { preview in
            preview.pushed.isEmpty ? nil : (layerID: preview.layerID ?? layerID, clips: preview.pushed)
        }
        if next?.layerID != pushedClips?.layerID || next?.clips != pushedClips?.clips {
            pushedClips = next
        }
    }

    /// The clips on `layer` that `move` pushes right, and where to.
    func pushed(on layer: TimelineLayer, by move: ClipMove, excluding movingID: UUID) -> [UUID: PushedClip] {
        guard move.push > .zero else { return [:] }
        var pushed: [UUID: PushedClip] = [:]
        for clip in layer.clips where clip.id != movingID && clip.startOffset >= move.pushFrom {
            pushed[clip.id] = PushedClip(from: clip.startOffset, to: CMTimeAdd(clip.startOffset, move.push))
        }
        return pushed
    }
}
