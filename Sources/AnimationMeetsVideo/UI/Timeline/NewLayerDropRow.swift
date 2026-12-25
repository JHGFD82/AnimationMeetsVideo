import SwiftUI

/// The rest of an area under its layers: media dropped here goes on a new
/// layer of the area's kind below the others, at the drop time. While some
/// is held over it, the layers' edge opens to show the place
/// (`LayerEdgeRow`); it is otherwise empty space.
struct NewLayerDropRow: View {
    let height: CGFloat
    let kind: LayerKind
    let edge: LayerEdgeModel
    let onDrop: ([MediaDragPayload], CGFloat) -> Bool

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .contentShape(Rectangle())
            .newLayerDrop(at: NewLayerPlace(kind: kind, end: .bottom), edge: edge, onDrop: onDrop)
    }
}

extension View {
    /// Takes media from the browser onto a new layer at `place`, the edge
    /// there opening while it is held over this. `onDrop` is given how far
    /// across it was dropped; where it says no, the edge springs shut.
    func newLayerDrop(
        at place: NewLayerPlace, edge: LayerEdgeModel, onDrop: @escaping ([MediaDragPayload], CGFloat) -> Bool
    ) -> some View {
        dropDestination(for: MediaDragPayload.self) { payloads, location in
            guard onDrop(payloads, location.x) else { return false }
            edge.layerWasMade()
            return true
        } isTargeted: { isTargeted in
            if isTargeted {
                edge.show(LayerEdgePull(open: place))
            } else if edge.pull?.place == place {
                edge.show(nil)
            }
        }
    }
}
