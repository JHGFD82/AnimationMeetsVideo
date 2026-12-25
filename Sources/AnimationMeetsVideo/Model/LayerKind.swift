import CoreMedia
import Foundation

/// What a layer holds, which decides the area of the timeline it sits in:
/// video at the top, sound in the middle, music at the bottom.
///
/// Sound and music are both audio and play the same way; the split is for
/// the person editing, so dialogue and effects can be kept apart from the
/// score. A clip with pictures only goes on a video layer, and a clip that
/// is only sound only goes on a sound or music layer.
enum LayerKind: String, CaseIterable, Identifiable {
    case video, sound, music

    var id: Self { self }

    var name: String {
        switch self {
        case .video: "Video"
        case .sound: "Sound"
        case .music: "Music"
        }
    }

    var isAudio: Bool { self != .video }
}

/// An end of an area's stack of layers.
enum LayerEnd: Sendable {
    case top, bottom
}

/// Where a new layer goes: above every layer of its kind, or below.
struct NewLayerPlace: Equatable, Sendable {
    var kind: LayerKind
    var end = LayerEnd.top
}

extension Timeline {
    /// Puts a layer above every other, or below.
    mutating func addLayer(_ layer: TimelineLayer, at end: LayerEnd) {
        switch end {
        case .top: layers.insert(layer, at: 0)
        case .bottom: layers.append(layer)
        }
    }

    /// Whether moving the clips onto a new layer there changes anything.
    /// Not when they are all there is on the layer now at that end, which
    /// would be left empty beside one just like it, unless `copying`, which
    /// leaves them; and not under every layer for an adjustment clip, which
    /// would have nothing to adjust.
    func gainsLayer(at place: NewLayerPlace, movingClips ids: Set<UUID>, copying: Bool = false) -> Bool {
        if place.end == .bottom, layers.contains(where: { $0.isAdjustment && $0.clips.contains { ids.contains($0.id) } }) { return false }
        if copying { return true }
        let lanes = layers.filter { $0.kind == place.kind }
        guard let outer = place.end == .top ? lanes.first : lanes.last, !outer.clips.isEmpty else { return true }
        return !outer.clips.allSatisfy { ids.contains($0.id) }
    }
}

extension EditingProject {
    /// Whether a clip can go on a layer of `kind`: pictures on video layers,
    /// sound alone on sound or music layers.
    func layerKind(_ kind: LayerKind, accepts clip: TimelineClip) -> Bool {
        isAudioOnly(clip) == kind.isAudio
    }

    /// Whether a layer takes a clip: its kind does, and an adjustment layer
    /// takes only adjustment clips, which no other layer takes.
    func layer(_ layer: TimelineLayer, accepts clip: TimelineClip) -> Bool {
        layer.isAdjustment == (clip.source == .adjustment) && layerKind(layer.kind, accepts: clip)
    }

    /// A clip of sound alone: an audio file, or sound detached from a video.
    /// Decided by what the clip is, not by whether its file has a sound
    /// track, so a silent audio file still belongs on an audio layer.
    func isAudioOnly(_ clip: TimelineClip) -> Bool {
        switch resolvedInfo(for: clip.source) {
        case .media(let media): media.kind == .audio || clip.streams == .audio
        case .timeline, .adjustment, .graphic, nil: false
        }
    }

    /// The kind of layer an asset goes on when nothing says otherwise:
    /// audio files are taken to be sound, everything else is video. Music
    /// is analyzed for beats, so only the person puts audio there.
    func defaultLayerKind(forAsset assetID: UUID) -> LayerKind {
        mediaClip(id: assetID)?.kind == .audio ? .sound : .video
    }

    /// Assets with a clip on a Music layer of any timeline: the ones whose
    /// beats are found.
    var assetsOnMusicLayers: Set<UUID> {
        var ids: Set<UUID> = []
        for timeline in timelines {
            for layer in timeline.layers where layer.kind == .music {
                for clip in layer.clips {
                    if case .media(let id) = clip.source { ids.insert(id) }
                }
            }
        }
        return ids
    }

    /// Moves a clip onto a new layer of `kind` at the top of the stack, as
    /// when it is dropped on the "new layer" zone, or at the bottom, as when
    /// it is dropped below an area's layers. It keeps its time, or starts at
    /// `start` when given (moved onto the timeline's frames). Returns the
    /// new layer, or nil if the clip can't go on that kind.
    @discardableResult
    mutating func moveClipToNewLayer(
        _ id: UUID, in timelineID: UUID, layer layerID: UUID, kind: LayerKind, end: LayerEnd = .top, at start: CMTime? = nil
    ) -> UUID? {
        guard let tIndex = timelines.firstIndex(id: timelineID),
              let lIndex = timelines[tIndex].layers.firstIndex(id: layerID),
              let cIndex = timelines[tIndex].layers[lIndex].clips.firstIndex(id: id),
              layerKind(kind, accepts: timelines[tIndex].layers[lIndex].clips[cIndex])
        else {
            return nil
        }
        var clip = timelines[tIndex].layers[lIndex].clips.remove(at: cIndex)
        // The project's music can start before a nested timeline does;
        // anything else can't.
        let earliest = kind == .music ? CMTimeMinimum(.zero, clip.startOffset) : .zero
        if let start = start ?? (clip.startOffset < earliest ? earliest : nil) {
            clip.startOffset = timelines[tIndex].placementTime(CMTimeMaximum(earliest, start), .nearest, frameLocked: isFrameLocked(clip))
        }
        var layer = TimelineLayer(customName: nil, kind: kind, clips: [clip])
        layer.isAdjustment = clip.source == .adjustment
        timelines[tIndex].addLayer(layer, at: end)
        return layer.id
    }

    /// The layers of one kind, top to bottom.
    func layers(of kind: LayerKind, in timeline: Timeline) -> [TimelineLayer] {
        timeline.layers.filter { $0.kind == kind }
    }
}
