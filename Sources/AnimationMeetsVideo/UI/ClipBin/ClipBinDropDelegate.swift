import SwiftUI

/// Takes media dragged from the browser into the clip bin. What is dragged
/// is asked of the drag itself (`MediaDragSession`), which knows it before
/// the drop does; clips dragged from the bin, timelines and anything else
/// aren't taken.
struct ClipBinDropDelegate: DropDelegate {
    /// Whether the bin takes any of these.
    let takes: ([MediaPiece]) -> Bool
    @Binding var isTargeted: Bool
    let onDrop: ([MediaPiece]) -> Void

    private var session: MediaDragSession { .shared }

    private func accepts(_ info: DropInfo) -> Bool {
        session.isDragging && !session.isFromBin && info.hasItemsConforming(to: [.text]) && takes(session.pieces)
    }

    func validateDrop(info: DropInfo) -> Bool { accepts(info) }

    func dropEntered(info: DropInfo) { isTargeted = accepts(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: accepts(info) ? .copy : .forbidden)
    }

    func dropExited(info: DropInfo) { isTargeted = false }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        guard accepts(info) else { return false }
        let pieces = session.pieces
        onDrop(pieces)
        // A drag SwiftUI started has no end of its own to tell the session.
        session.end()
        return true
    }
}
