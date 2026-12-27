import SwiftUI

/// The menu item that removes one area's empty layers, in the menus of the
/// area's title, its layers' names and the empty space of its tracks. It
/// names the area, since the others keep theirs.
struct RemoveUnusedLayersButton: View {
    let kind: LayerKind
    let hasUnused: Bool
    let action: () -> Void

    var body: some View {
        Button("Remove Unused \(kind.name) Layers", role: .destructive, action: action)
            .disabled(!hasUnused)
    }
}

extension TimelineView {
    /// Removes the empty layers of one area, as one edit.
    func removeUnusedLayers(_ kind: LayerKind) {
        if let selectedLayerID, timeline.unusedLayers(kind).contains(selectedLayerID) { self.selectedLayerID = nil }
        let timelineID = timelineID
        host.dispatch(.editProject { $0.removeUnusedLayers(kind, in: timelineID) })
    }
}
