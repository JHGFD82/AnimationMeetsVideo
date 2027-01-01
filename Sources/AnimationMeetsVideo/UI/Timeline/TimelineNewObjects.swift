import CoreMedia
import SwiftUI

// New objects on the timeline: where its own buttons put them, and
// scrolling to a layer made for one (`NewObjects`).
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
        }
    }

    /// Scrolls an area, `room` high, to a layer of it: up to one made for a
    /// new object at the top, gliding. To one clips were added on, which is
    /// mostly the lowest, it goes at once, no farther than it takes, as an
    /// area goes back to where it was left: the scroll view's own
    /// `scrollTo` never went down to a layer, tested with room and without.
    func showNewLayer(_ shown: NewObjects.Shown, _ block: LayerBlock, in scroller: ScrollViewProxy, room: CGFloat) {
        // Once each: an undo and redo bring the layer back by themselves.
        guard shown.id != shownNewLayerID else { return }
        shownNewLayerID = shown.id
        guard shown.glides else {
            let kind = block.layer.kind, offset = areaScroller(kind).offset ?? 0
            let wanted = EdgeAutoScroll.offset(showing: block.top...(block.top + block.clipRowHeight), in: room, from: offset)
            if wanted != offset { restoreAreaOffsets(viewportModel.restoringAreaOffsets.merging([kind: wanted]) { $1 }) }
            return
        }
        // Once the mark is laid out to scroll to.
        Task {
            withAnimation(Design.Motion.respecting(Design.Motion.glide)) { scroller.scrollTo(shown.id) }
        }
    }
}
