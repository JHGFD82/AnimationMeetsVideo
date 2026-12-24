import CoreMedia
import SwiftUI

/// The markers on a clip: flags along its top, and what VoiceOver does
/// with them, since the block is one element.
extension ClipBlockView {
    func placedMarkers(of clip: TimelineClip) -> [PlacedMarker] {
        clip.placedMarkers(frame: Timeline.frameDuration(for: model.frameRate))
    }

    @ViewBuilder
    func markerFlags(of shown: TimelineClip) -> some View {
        ForEach(placedMarkers(of: shown)) { marker in
            let x = marker.time.seconds * model.pixelsPerSecond
            if x >= model.visibleX.lowerBound - 8, x <= model.visibleX.upperBound + 8 {
                MarkerFlag(
                    marker: marker, x: { $0.seconds * model.pixelsPerSecond }, pixelsPerSecond: model.pixelsPerSecond,
                    frameRate: model.frameRate, height: model.height,
                    isEditable: model.tool == .arrow && !model.isLocked, actions: handlers.markers
                )
            }
        }
    }

    @ViewBuilder
    func markerEditActions(_ frame: CMTime) -> some View {
        ForEach(placedMarkers(of: model.clip)) { marker in
            let name = marker.name.isEmpty ? "marker at \(marker.time.timecode(frameRate: model.frameRate))" : "marker \(marker.name)"
            Button("Go to \(name)") { handlers.markers.seek(marker.time) }
            Button("Move \(name) one frame earlier") { handlers.markers.move(marker.id, CMTimeSubtract(marker.time, frame)) }
            Button("Move \(name) one frame later") { handlers.markers.move(marker.id, CMTimeAdd(marker.time, frame)) }
            Button("Rename \(name)") { handlers.markers.rename(marker) }
            Button("Delete \(name)") { handlers.markers.delete(marker.id) }
        }
    }
}
