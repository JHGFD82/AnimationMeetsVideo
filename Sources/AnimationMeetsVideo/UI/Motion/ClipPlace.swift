import CoreGraphics
import CoreMedia
import Foundation

/// Where a clip is drawn in the window, for a move to grow out of it or fly
/// to it (docs/interface-motion.md). In SwiftUI's global space.
struct ClipPlace: Equatable {
    /// The whole clip, scrolled out of view or not.
    var frame: CGRect
    /// The part of its area clips are seen in, beside the layer names.
    var tracks: CGRect

    /// How much of an edge a move to a clip out of view ends at.
    static let edge: CGFloat = 24
    /// The size of a clip that isn't there yet, for a move setting off to
    /// it before it is.
    static let guess = CGSize(width: 96, height: 54)

    /// The part of the clip in view; nil when none of it is.
    var shown: CGRect? {
        let shown = frame.intersection(tracks)
        return shown.width >= 1 && shown.height >= 1 ? shown : nil
    }

    /// Where a move to the clip ends: the part of it in view, or a sliver
    /// at the side it is out of view on.
    var landing: CGRect {
        if let shown { return shown }
        let size = CGSize(width: min(Self.edge, tracks.width), height: min(max(frame.height, 1), tracks.height))
        return CGRect(
            x: frame.minX.clamped(between: tracks.minX, and: tracks.maxX - size.width),
            y: frame.minY.clamped(between: tracks.minY, and: tracks.maxY - size.height),
            width: size.width, height: size.height
        )
    }
}

extension TimelineGeometryStore {
    /// The part of an area its clips are seen in, beside the layer names.
    func tracks(of kind: LayerKind) -> CGRect? {
        guard let area = areas[kind] else { return nil }
        return CGRect(x: namesColumn.maxX, y: area.minY, width: max(0, area.maxX - namesColumn.maxX), height: area.height)
    }

    /// Where the clip `id` of `timeline` is, zoomed to `pixelsPerSecond`;
    /// nil if it isn't in it, or its area is hidden.
    func place(ofClip id: UUID, in timeline: Timeline, pixelsPerSecond: CGFloat) -> ClipPlace? {
        for layer in timeline.layers {
            guard let clip = layer.clips.first(id: id) else { continue }
            guard let row = layerRows[layer.id], let tracks = tracks(of: layer.kind) else { return nil }
            let start = row.minX + CGFloat(clip.startOffset.seconds) * pixelsPerSecond
            let end = row.minX + CGFloat(clip.endOffset.seconds) * pixelsPerSecond
            return ClipPlace(frame: CGRect(x: start, y: row.minY, width: max(2, end - start), height: row.height), tracks: tracks)
        }
        return nil
    }

    /// About where a clip will be that is put on `layerID`, `x` along the
    /// tracks as they are scrolled: as high as the layer, or without one at
    /// the bottom of the area, where a new layer would go.
    func place(at x: CGFloat, onLayer layerID: UUID?, of kind: LayerKind) -> ClipPlace? {
        guard let tracks = tracks(of: kind) else { return nil }
        let row = layerID.flatMap { layerRows[$0] }
        let height = row?.height ?? min(ClipPlace.guess.height, tracks.height)
        return ClipPlace(
            frame: CGRect(x: tracks.minX + x, y: row?.minY ?? tracks.maxY - height, width: ClipPlace.guess.width, height: height), tracks: tracks
        )
    }
}
