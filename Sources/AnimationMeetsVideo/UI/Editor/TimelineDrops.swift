import CoreMedia
import SwiftUI

/// Puts what is dropped on the timeline, or added to it from the clip bin,
/// on its layers. Made for each drop; importing files goes on after it.
@MainActor
struct TimelineDrops {
    @Binding var project: EditingProject
    let timelineID: UUID
    @Binding var selection: TimelineSelection?
    /// Whether video comes with its own sound muted.
    let mutesSound: Bool
    /// Whether `timelineID` is still the timeline shown, asked once files
    /// have been read: another one opened meanwhile, they aren't placed on
    /// one no longer shown (taking the selection from the one that is).
    let isShown: () -> Bool
    let packageURL: URL?
    let imports: MediaImports?
    /// Scrolls the timeline to a layer made for what was dropped.
    let newObjects: NewObjects
    /// Says why a file couldn't be imported.
    let onError: (String) -> Void

    /// Puts pieces on the timeline and selects the first new clip
    /// (`EditingProject.placePieces`). Returns whether they were placed.
    @discardableResult
    func place(
        _ pieces: [MediaPiece], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?, takingFromBin binClipIDs: [UUID] = []
    ) -> Bool {
        put(pieces) {
            $0.placePieces(
                pieces, in: timelineID, onLayer: layerID, at: time, newLayerKind: newLayer?.kind, end: newLayer?.end ?? .top,
                mutingSound: mutesSound, takingFromBin: binClipIDs
            )
        } != nil
    }

    /// Adds clips of the clip bin without a drag, at the playhead, as Add
    /// to Timeline in the browser does (`EditingProject.addAtPlayhead`).
    /// Returns the layer the first went on, or nil if none did.
    @discardableResult
    func add(_ pieces: [MediaPiece], atPlayhead time: CMTime, takingFromBin binClipIDs: [UUID]) -> UUID? {
        put(pieces) { $0.addAtPlayhead(pieces, in: timelineID, at: time, mutingSound: mutesSound, takingFromBin: binClipIDs) }
    }

    /// Places pieces by `change`, as one edit, and selects the first new
    /// clip; says why where sound alone can't go there. Returns its layer.
    private func put(_ pieces: [MediaPiece], by change: (inout EditingProject) -> (layerID: UUID, clipID: UUID)?) -> UUID? {
        var edited = project
        guard let first = change(&edited) else {
            RefusalNotice.shared.tellIfSound(pieces, refusedBy: timelineID, in: project)
            return nil
        }
        let before = project.timeline(id: timelineID)
        project = edited
        newObjects.showMediaLayer(first.layerID, newTo: before)
        selection = TimelineSelection(timelineID: timelineID, layerID: first.layerID, timelineClipID: first.clipID)
        return first.layerID
    }

    /// Files dragged in from the Finder are imported into the library, then
    /// placed whole as media dropped there would be. A kind they don't all
    /// suit gives way to each file's own.
    func drop(_ urls: [URL], onLayer layerID: UUID?, at time: CMTime, newLayer: NewLayerPlace?) {
        // SVG files are drawn where they land, as shape layers, and don't
        // go into the library (docs/graphic-layers.md, "SVG").
        let vectors = MediaImportFlow.vectorFiles(urls)
        if !vectors.isEmpty { draw(vectors, onLayer: layerID, end: newLayer?.end ?? .top, at: time) }
        let urls = urls.filter { !vectors.contains($0) }
        guard !urls.isEmpty else { return }
        Task {
            guard let imported = await MediaImportFlow.importDropped(
                urls, packageURL: packageURL, project: $project, imports: imports, onError: onError
            ) else { return }
            let pieces = imported.map { MediaPiece(assetID: $0.id, start: .zero, end: $0.duration) }
            // Otherwise the files stay in the library.
            guard isShown() else { return }
            if !place(pieces, onLayer: layerID, at: time, newLayer: newLayer), newLayer != nil {
                place(pieces, onLayer: nil, at: time, newLayer: nil)
            }
        }
    }

    /// Each SVG file read, as a clip drawing it at `time`: the first on
    /// `layerID` where it can go there, the rest each on a new layer at the
    /// top, or the bottom. The last made is selected.
    private func draw(_ urls: [URL], onLayer layerID: UUID?, end: LayerEnd, at time: CMTime) {
        Task {
            let (arts, message) = await MediaImportFlow.readVectors(urls)
            if let message { onError(message) }
            guard isShown() else { return }
            let before = project.timeline(id: timelineID)
            var last: (layerID: UUID, clipID: UUID)?
            for (index, art) in arts.enumerated() {
                let made = if index == 0, let layerID {
                    project.addVectorArt(art, to: timelineID, onLayer: layerID, at: time)
                } else {
                    project.addVectorLayer(
                        art, to: timelineID, at: end == .bottom ? project.timeline(id: timelineID)?.layers.count ?? 0 : 0, from: time
                    )
                }
                last = made ?? last
            }
            if let last {
                newObjects.showMediaLayer(last.layerID, newTo: before)
                selection = TimelineSelection(timelineID: timelineID, layerID: last.layerID, timelineClipID: last.clipID)
            }
        }
    }
}
