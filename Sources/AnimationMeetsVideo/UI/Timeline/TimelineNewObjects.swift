import CoreMedia
import SwiftUI

// New objects on the timeline: where its own buttons put them, and
// scrolling to a layer made for one, or for media (`NewObjects`).
extension TimelineView {
    /// The clip a new object goes beside: the one selected here.
    var clipForNewObjects: UUID? { selection.flatMap { $0.timelineID == timelineID ? $0.timelineClipID : nil } }

    /// Lets the panels that make objects know the scale.
    func tellScale() {
        let duration = timeline.duration.seconds, frameRate = timeline.frameRate
        newObjects?.pixelsPerSecond = { [weak viewportModel] in
            viewportModel.map { $0.viewport(durationSeconds: duration, frameRate: frameRate, width: $0.trackAreaWidth).pixelsPerSecond }
        }
    }

    /// The layer last asked for, if it is among an area's.
    func newLayerToShow(among blocks: [LayerBlock]) -> NewObjects.Shown? {
        guard let shown = newObjects?.toShow, blocks.contains(where: { $0.id == shown.layerID }) else { return nil }
        return shown
    }

    /// What the area scrolls to, over that layer. It stays once scrolled to:
    /// a scroll is worked out in the update after it is asked for, and goes
    /// nowhere if its target went in that same one.
    @ViewBuilder
    func newLayerMark(_ shown: NewObjects.Shown?, among blocks: [LayerBlock]) -> some View {
        if let shown, let block = blocks.first(where: { $0.id == shown.layerID }) {
            Color.clear
                .frame(width: 1, height: block.clipRowHeight)
                .id(shown.id)
                .padding(.top, block.top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if litNewLayerID == shown.id {
                // The whole row: its clip may be out of view sideways.
                ClipFocusHighlight(strength: 0.35) { if litNewLayerID == shown.id { litNewLayerID = nil } }
                    .frame(maxWidth: .infinity)
                    .frame(height: block.clipRowHeight)
                    .padding(.top, block.top)
            }
        }
    }

    /// What shows of an area's layers, as it is scrolled now; nil before
    /// it is laid out.
    func areaWindow(_ kind: LayerKind) -> AreaWindow? {
        guard let offset = areaScrollers[kind]?.offset, let height = geometryStore.areas[kind]?.height else { return nil }
        return AreaWindow(top: offset, height: height)
    }

    /// Scrolls an area to a layer of it: up to one made for a new object at
    /// the top, gliding. To one clips were added on, which is mostly the
    /// lowest, it goes at once (`scrollArea`): the scroll view's own
    /// `scrollTo` never went down to a layer, tested with room and without.
    func showNewLayer(_ shown: NewObjects.Shown, _ block: LayerBlock, in scroller: ScrollViewProxy) {
        // Once each: an undo and redo bring the layer back by themselves.
        guard shown.id != shownNewLayerID else { return }
        shownNewLayerID = shown.id
        // As it is scrolled now, before it goes there.
        if shown.isLit, areaWindow(block.layer.kind)?.end(hiding: block.top, height: block.clipRowHeight) != nil {
            litNewLayerID = shown.id
        }
        guard shown.glides else {
            return scrollArea(block.layer.kind, toShow: block.top...(block.top + block.clipRowHeight))
        }
        // Once the mark is laid out to scroll to.
        Task {
            withAnimation(Design.Motion.respecting(Design.Motion.glide)) { scroller.scrollTo(shown.id) }
        }
    }

    /// Scrolls an area no farther than it takes to show `span`, down its
    /// layers, within half a second. Measured again each frame until it has
    /// stayed there for a few: a new layer has yet to be laid out, and a
    /// clip that makes the timeline longer can bring up the scrollbar under
    /// the areas, which leaves them less room.
    private func scrollArea(_ kind: LayerKind, toShow span: ClosedRange<CGFloat>) {
        let scroller = areaScroller(kind), shown = viewportModel.shown
        viewportModel.restoringAreaOffsets[kind] = nil
        Task { @MainActor [viewportModel] in
            var settled = 0
            for _ in 0..<30 where settled < 4 {
                try? await Task.sleep(for: .milliseconds(16))
                guard viewportModel.shown == shown else { return }
                guard let offset = scroller.offset, let room = scroller.room else { continue }
                let wanted = EdgeAutoScroll.offset(showing: span, in: room, from: offset)
                let isThere = abs(wanted - offset) < 0.5
                settled = isThere ? settled + 1 : 0
                if !isThere { scroller.scroll(toOffset: wanted) }
            }
        }
    }
}
