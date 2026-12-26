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

    /// The layer to scroll to, if it is among an area's and hasn't been yet.
    func newLayerToShow(among blocks: [LayerBlock]) -> NewObjects.Shown? {
        guard let shown = newObjects?.toShow, shown.id != shownNewLayerID, blocks.contains(where: { $0.id == shown.layerID }) else { return nil }
        return shown
    }

    /// What the area scrolls to, over that layer.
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

    func showNewLayer(_ id: UUID?, in scroller: ScrollViewProxy) {
        guard let id else { return }
        // Once the mark is laid out to scroll to.
        Task {
            withAnimation(Design.Motion.respecting(Design.Motion.glide)) { scroller.scrollTo(id) }
            shownNewLayerID = id
        }
    }
}
