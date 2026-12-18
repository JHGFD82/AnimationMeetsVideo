import CoreMedia
import Foundation

extension EditingProject {
    /// Puts songs with their beats, in their files' own time, on Main's
    /// first Music layer, end to end after the music there, making a layer
    /// when it has none. A song whose file the project has already is used
    /// as it is: given the beats if it has none of the person's, and
    /// placed only if it is on no Music layer.
    ///
    /// Returns the names of the songs placed, the layer they are on, and
    /// the names of those on a Music layer already.
    mutating func addBeatMatchedSongs(_ songs: [(clip: MediaClip, map: BeatMap)]) -> (layerID: UUID?, added: [String], present: [String]) {
        func path(_ clip: MediaClip) -> String? { clip.url?.standardizedFileURL.resolvingSymlinksInPath().path }
        var layerID: UUID?, added: [String] = [], present: [String] = []
        for song in songs {
            let index: Int
            if let known = clips.firstIndex(where: { path($0) != nil && path($0) == path(song.clip) }) {
                index = known
            } else {
                addMedia(song.clip)
                index = clips.count - 1
            }
            if clips[index].beatMap.isEmpty {
                clips[index].beatMap = song.map.shifted(by: CMTimeSubtract(.zero, clips[index].alignmentOffset))
            }
            let asset = clips[index]
            let music = (timeline(id: rootTimelineID)?.layers ?? []).filter { $0.kind == .music }
            if music.contains(where: { $0.clips.contains { $0.source == .media(asset.id) } }) {
                present.append(asset.name)
                continue
            }
            let piece = MediaPiece(assetID: asset.id, start: .zero, end: asset.duration)
            let end = music.flatMap(\.clips).map(\.endOffset).max() ?? .zero
            if let layer = music.first {
                guard addPieces([piece], intoLayer: layer.id, in: rootTimelineID, at: end) != nil else { continue }
                layerID = layer.id
            } else {
                guard let placed = addPieces([piece], intoTimeline: rootTimelineID, kind: .music) else { continue }
                layerID = placed.layerID
            }
            added.append(asset.name)
        }
        return (layerID, added, present)
    }
}
