import SwiftUI
import UniformTypeIdentifiers

/// The rest of an area under its layers: media, a shape, a generator or a
/// file dropped here goes on a new layer of the area's kind below the
/// others, at the drop time. While some is held over it, the layers' edge
/// opens to show the place (`LayerEdgeRow`); it is otherwise empty space.
struct NewLayerDropRow: View {
    let height: CGFloat
    let kind: LayerKind
    let edge: LayerEdgeModel
    let onDrop: ([MediaDragPayload], CGFloat) -> Bool
    let onDropObjects: ([ClipDropPayload], CGFloat) -> Bool

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .contentShape(Rectangle())
            .newLayerDrop(at: NewLayerPlace(kind: kind, end: .bottom), edge: edge, onDrop: onDrop, onDropObjects: onDropObjects)
    }
}

extension View {
    /// Takes media from the browser onto a new layer at `place`, and shapes,
    /// generators and files (`onDropObjects`), the edge there opening while
    /// it is held over this. Each is given how far across it was dropped;
    /// where it says no, the edge springs shut.
    func newLayerDrop(
        at place: NewLayerPlace, edge: LayerEdgeModel, onDrop: @escaping ([MediaDragPayload], CGFloat) -> Bool,
        onDropObjects: @escaping ([ClipDropPayload], CGFloat) -> Bool
    ) -> some View {
        self.onDrop(of: [.text, .url], delegate: NewLayerPlaceDropDelegate(place: place, edge: edge, onDrop: onDrop, onDropObjects: onDropObjects))
    }
}

/// `newLayerDrop`'s delegate. One target for both kinds of drag, since
/// AppKit offers a drag over it to nothing behind it.
private struct NewLayerPlaceDropDelegate: DropDelegate {
    let place: NewLayerPlace
    let edge: LayerEdgeModel
    let onDrop: ([MediaDragPayload], CGFloat) -> Bool
    let onDropObjects: ([ClipDropPayload], CGFloat) -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        info.makesClips || MediaDragSession.shared.isDragging && info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) {
        edge.show(LayerEdgePull(open: place))
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func dropExited(info: DropInfo) { shut() }

    private func shut() {
        if edge.pull?.place == place { edge.show(nil) }
    }

    func performDrop(info: DropInfo) -> Bool {
        let x = info.location.x
        MediaDragSession.shared.end()
        let urls = info.itemProviders(for: [.url]), texts = info.itemProviders(for: [.text])
        guard !urls.isEmpty || !texts.isEmpty else { return false }
        Task { @MainActor in
            let taken: Bool
            if urls.isEmpty {
                let payloads = await DroppedPayloads.load(MediaDragPayload.self, from: texts)
                taken = !payloads.isEmpty && onDrop(payloads, x)
            } else {
                let payloads = await DroppedPayloads.load(ClipDropPayload.self, from: urls)
                taken = !payloads.isEmpty && onDropObjects(payloads, x)
            }
            if taken { edge.layerWasMade() } else { shut() }
        }
        return true
    }
}
