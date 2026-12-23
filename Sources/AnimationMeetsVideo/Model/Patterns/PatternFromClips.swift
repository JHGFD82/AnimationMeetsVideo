import CoreMedia
import Foundation

// New Pattern from Clips (docs/pattern-designer.md, "The designer").
extension EditingProject {
    /// The clips among `ids` that New Pattern from Clips takes: those with a
    /// picture. Sound alone has no place in a cell.
    func clipsForPattern(_ ids: Set<UUID>, in timelineID: UUID) -> Set<UUID> {
        guard let timeline = timeline(id: timelineID) else { return [] }
        return Set(timeline.layers.filter { $0.kind == .video }.flatMap(\.clips).filter { ids.contains($0.id) && $0.streams != .audio }.map(\.id))
    }

    /// Makes a pattern of copies of the clips, their own from then on, with
    /// the settings of their timeline: at the times they have to one
    /// another, the earliest at the pattern's start, on layers in their
    /// order, the lowest of which stops at the cell. The copies are without
    /// sound. With `hidingOriginals` the clips are turned off, their sound
    /// detached first so that it still plays. The pattern's ID, or nil where
    /// none of the clips has a picture.
    mutating func newPattern(from ids: Set<UUID>, in timelineID: UUID, hidingOriginals: Bool = false) -> UUID? {
        let ids = clipsForPattern(ids, in: timelineID)
        guard let source = timeline(id: timelineID), let start = source.layers.flatMap(\.clips).filter({ ids.contains($0.id) }).map(\.startOffset).min()
        else { return nil }
        var layers: [TimelineLayer] = []
        for layer in source.layers {
            var copy = layer
            copy.clips = layer.clips.compactMap { clip in
                guard ids.contains(clip.id) else { return nil }
                var copy = clip
                copy.startOffset = CMTimeSubtract(clip.startOffset, start)
                if clip.streams == .videoAndAudio, canDetachAudio(clip) {
                    copy.streams = .video
                    copy.soundMuted = false
                    copy.audioEffects = []
                }
                copy.music = nil
                // One that joins it to a clip left behind has nothing to
                // come from.
                if let before = predecessor(joining: clip, among: layer.clips), !ids.contains(before.id) { copy.transitionIn = nil }
                return copy
            }
            guard !copy.clips.isEmpty else { continue }
            copy.cellReach = .overhangs
            copy.isHidden = false
            layers.append(copy)
        }
        let kept = Set(layers.map(\.id))
        for l in layers.indices {
            // As in `nestClips`: what a layer left behind did for it is over.
            if layers[l].mask != nil, source.maskLayer(of: layers[l].id).map({ kept.contains($0.id) }) != true { layers[l].mask = nil }
            for c in layers[l].clips.indices {
                if let reach = layers[l].clips[c].reach, !kept.contains(reach) { layers[l].clips[c].reach = nil }
            }
        }
        // Not a layer that only cuts another, or works on those below.
        if let lowest = layers.lastIndex(where: { !$0.isAdjustment }) { layers[lowest].cellReach = .cutToCell }

        let id = addPattern(name: newPatternName(), like: source)
        // The copies' own IDs, and what refers to them.
        let copies = Timeline(name: "", layers: layers, frameSize: source.frameSize, frameRate: source.frameRate, colorSpace: source.colorSpace).duplicated()
        updateTimeline(id) { $0.layers = copies.layers }
        if hidingOriginals { hidePictures(of: ids, in: timelineID) }
        return id
    }

    /// Turns the clips off, their linked sound detached first so that it
    /// goes on playing.
    private mutating func hidePictures(of ids: Set<UUID>, in timelineID: UUID) {
        for layer in timeline(id: timelineID)?.layers ?? [] where layer.clips.contains(where: { ids.contains($0.id) && canDetachAudio($0) }) {
            // Muted sound stays silent: detaching would unmute it.
            let sounding = Set(layer.clips.filter { ids.contains($0.id) && !$0.soundMuted && $0.enabled }.map(\.id))
            detachAudio(of: sounding, in: timelineID, layer: layer.id)
        }
        for id in ids { editClip(id, in: timelineID) { $0.enabled = false } }
    }
}
