import CoreMedia
import SwiftUI

extension TimelineGeometryStore {
    /// Where a press is that is on no clip, layer name or section.
    enum EmptySpace: Equatable {
        /// In the tracks: on a layer's row between its clips, or in an
        /// area's space under its layers. A drag from here lassos, and a
        /// click moves the playhead.
        case tracks
        /// Beside them: in a lane under a layer's row (its sound, volume,
        /// parameters or an open joint) where the layer has no clip, or in
        /// the sections' lane between sections. A drag from here lassos
        /// too, but a click only lets go of what is selected.
        case besideTracks
        /// An area's title bar, which a drag resizes the areas by. A click
        /// lets go of what is selected.
        case titleBar
    }

    /// How near a clip's edge a press in a lane still counts as on it: a
    /// keyframe at the clip's start or end is drawn half outside it.
    static let laneReach: CGFloat = 8

    /// The empty space of `timeline` a window point is in, or nil on
    /// something there to be clicked, or outside the tracks.
    func emptySpace(at point: CGPoint, of timeline: Timeline, viewport: TimelineViewport) -> EmptySpace? {
        guard point.x >= namesColumn.maxX else { return nil }
        func isOn(_ start: CMTime, _ end: CMTime, from minX: CGFloat, reach: CGFloat) -> Bool {
            let x0 = minX + CGFloat(start.seconds) * viewport.pixelsPerSecond
            let x1 = max(x0 + 2, minX + CGFloat(end.seconds) * viewport.pixelsPerSecond)
            return point.x >= x0 - reach && point.x <= x1 + reach
        }
        if sectionLane.contains(point) {
            let zero = sectionLane.minX + viewport.x(atSeconds: 0)
            return timeline.sections.contains { isOn($0.start, $0.end, from: zero, reach: 0) } ? nil : .besideTracks
        }
        guard let (kind, area) = areas.first(where: { $0.value.contains(point) }) else {
            // Between the areas are their title bars.
            return areasFrame.contains(point) ? .titleBar : nil
        }
        // The layer whose row the point is on, or under.
        var owner: (layer: TimelineLayer, row: CGRect)?
        for layer in timeline.layers where layer.kind == kind {
            guard let row = layerRows[layer.id], row.minY <= point.y, row.minY >= owner?.row.minY ?? -.infinity else { continue }
            owner = (layer, row)
        }
        guard let owner else { return .tracks }
        if owner.row.contains(point) {
            // Trim handles reach a little past a clip's edges.
            let reach = ClipBlockView.trimHandleWidth / 2
            return owner.layer.clips.contains { isOn($0.startOffset, $0.endOffset, from: owner.row.minX, reach: reach) } ? nil : .tracks
        }
        if point.y >= layers[kind]?.maxY ?? area.maxY { return .tracks }
        // A layer's volume may have keyframes where it has no clip.
        let isOnSomething = owner.layer.clips.contains { isOn($0.startOffset, $0.endOffset, from: owner.row.minX, reach: Self.laneReach) }
            || owner.layer.volume.keyframes.contains { isOn($0.time, $0.time, from: owner.row.minX, reach: Self.laneReach) }
        return isOnSomething ? nil : .besideTracks
    }
}
