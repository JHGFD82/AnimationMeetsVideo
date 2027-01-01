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

    func showNewLayer(_ id: UUID?, among blocks: [LayerBlock], in scroller: ScrollViewProxy) {
        // Once each: an undo and redo bring the layer back by themselves.
        guard let id, id != shownNewLayerID else { return }
        shownNewLayerID = id
        if let shown = newLayerToShow(among: blocks), shown.isLit, let block = blocks.first(where: { $0.id == shown.layerID }),
           areaWindow(block.layer.kind)?.end(hiding: block.top, height: block.clipRowHeight) != nil {
            litNewLayerID = id
        }
        // Once the mark is laid out to scroll to.
        Task {
            withAnimation(Design.Motion.respecting(Design.Motion.glide)) { scroller.scrollTo(id) }
        }
    }
}
