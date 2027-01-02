import CoreMedia
import Foundation

/// A stretch of one asset to put on a timeline, in the asset's original
/// time: a whole clip, a scene, or a range picked in the browser. Or, with
/// `isTimeline`, a stretch of a timeline in its own time, which goes down
/// as that timeline embedded; `assetID` is then the timeline's ID.
struct MediaPiece: Equatable, Sendable {
    var assetID: UUID
    var start: CMTime
    var end: CMTime
    var isTimeline = false

    /// A stretch of a timeline, all of it unless `start` and `end` say.
    static func timeline(_ id: UUID, from start: CMTime, to end: CMTime) -> MediaPiece {
        MediaPiece(assetID: id, start: start, end: end, isTimeline: true)
    }

    /// What a clip of it plays.
    var source: ClipSource {
        isTimeline ? .timeline(assetID) : .media(assetID)
    }
}

extension TimelineClip {
    /// The stretch of its asset the clip plays, which Show in Assets
    /// picks there; nil for clips that aren't of media.
    var footagePiece: MediaPiece? {
        guard case .media(let assetID) = source else { return nil }
        let played = playedRange
        return MediaPiece(assetID: assetID, start: played.start, end: played.end)
    }
}

extension EditingProject {
    /// Whether a piece can go into `timelineID`: its asset is there, or its
    /// timeline can be embedded there (not in itself, nor in a timeline it
    /// is drawn into).
    /// Sound alone can't go in a pattern.
    func canPlace(_ piece: MediaPiece, in timelineID: UUID) -> Bool {
        if piece.isTimeline { return canEmbed(piece.assetID, into: timelineID) }
        guard let media = mediaClip(id: piece.assetID) else { return false }
        return media.kind != .audio || timeline(id: timelineID)?.isPattern != true
    }

    /// Whether `pieces` can all go into `timelineID` together, as a drop
    /// onto a timeline in the browser puts them: there are some, and each
    /// can be placed there.
    func canPlaceAll(_ pieces: [MediaPiece], in timelineID: UUID) -> Bool {
        !pieces.isEmpty && pieces.allSatisfy { canPlace($0, in: timelineID) }
    }

    /// The kind of new layer a piece goes on by itself: a timeline's is video.
    func defaultLayerKind(for piece: MediaPiece) -> LayerKind {
        piece.isTimeline ? .video : defaultLayerKind(forAsset: piece.assetID)
    }

    /// Puts pieces on the timeline as ordinary clips, back to back with no
    /// gaps in the order given, from `start`. The media is not touched; each
    /// clip is its asset trimmed to the piece.
    ///
    /// They go on one new layer at the top of its area, or with `end` at the
    /// bottom (a drop below the area's layers). With `kind` (a drop
    /// on an area) every piece must suit that kind, or nothing is added.
    /// Without, each piece goes on a new layer of its asset's default kind,
    /// one layer per kind, keeping its time in the run, so video and sound
    /// picked together land as one run across two layers. With
    /// `mutingSound`, video clips come with their sound muted (see
    /// `TimelineClip.soundMuted`). Returns the layer of the first piece and
    /// every new clip's ID, in the pieces' order; nil for an unknown asset
    /// or timeline.
    @discardableResult
    mutating func addPieces(
        _ pieces: [MediaPiece],
        intoTimeline timelineID: UUID,
        at start: CMTime = .zero,
        kind: LayerKind? = nil,
        end: LayerEnd = .top,
        mutingSound: Bool = false
    ) -> (layerID: UUID, clipIDs: [UUID])? {
        guard !pieces.isEmpty, pieces.allSatisfy({ canPlace($0, in: timelineID) }),
              let index = timelines.firstIndex(id: timelineID)
        else { return nil }

        let timeline = timelines[index]
        var offset = start
        var layers: [TimelineLayer] = []
        var clipIDs: [UUID] = []
        for piece in pieces {
            var clip = clip(of: piece, in: timeline)
            clip.startOffset = timeline.placementTime(CMTimeMaximum(.zero, offset), .nearest, frameLocked: isFrameLocked(clip))
            if mutingSound, hasLinkedAudio(clip) { clip.soundMuted = true }
            let pieceKind = kind ?? defaultLayerKind(for: piece)
            guard layerKind(pieceKind, accepts: clip) else { return nil }
            if let layer = layers.firstIndex(where: { $0.kind == pieceKind }) {
                layers[layer].clips.append(clip)
            } else {
                layers.append(TimelineLayer(customName: nil, kind: pieceKind, clips: [clip]))
            }
            clipIDs.append(clip.id)
            offset = clip.endOffset
        }
        if timeline.isPattern { layers = layers.map { fittedToCell($0, in: timeline) } }
        // At the top, the first piece's ends up first. An empty layer of a
        // pattern stands in for one at the top, or anywhere while nothing
        // is on the pattern yet.
        let standsIn = end == .top || !timeline.hasContent
        for l in end == .top ? Array(layers.indices.reversed()) : Array(layers.indices) {
            if standsIn, let empty = emptyLayer(for: layers[l], in: timelines[index]) {
                layers[l].id = timelines[index].layers[empty].id
                timelines[index].layers[empty].clips = layers[l].clips
            } else {
                timelines[index].addLayer(layers[l], at: end)
            }
        }
        settlePatternClips()
        return (layers[0].id, clipIDs)
    }

    /// Puts pieces on an existing layer, back to back, landing as a clip
    /// moved there would (`insertion(lasting:...)`): dropped inside a clip
    /// they go to its nearer edge, and the clips from there on move right
    /// just far enough to make room, but for clips tied to the music.
    /// Stills are cut short to the room there is instead, where there is
    /// any (`stillsCutToRoom`).
    /// Nothing is added unless the layer is the right kind for every piece
    /// and has room; returns the new clips' IDs.
    /// `mutingSound` mutes video clips' sound, as for a new layer.
    @discardableResult
    mutating func addPieces(
        _ pieces: [MediaPiece],
        intoLayer layerID: UUID,
        in timelineID: UUID,
        at start: CMTime,
        mutingSound: Bool = false
    ) -> [UUID]? {
        guard let tIndex = timelines.firstIndex(id: timelineID),
              let lIndex = timelines[tIndex].layers.firstIndex(id: layerID),
              let (clips, move) = pieceInsertion(pieces, onLayer: layerID, in: timelineID, at: start, mutingSound: mutingSound)
        else { return nil }

        let timeline = timelines[tIndex]
        var layerClips = timeline.layers[lIndex].clips
        layerClips.makeRoom(for: move)
        var cursor = move.start
        for var clip in clips {
            clip.startOffset = timeline.placementTime(cursor, .nearest, frameLocked: isFrameLocked(clip))
            layerClips.append(clip)
            cursor = clip.endOffset
        }
        timelines[tIndex].layers[lIndex].clips = layerClips.sorted { $0.startOffset < $1.startOffset }
        settlePatternClips()
        return clips.map(\.id)
    }

    /// A piece as a clip of `timeline`, not yet placed. All of a still
    /// pattern goes down as long as a still does, not the frame it may be
    /// long, which would be a clip too thin to see.
    private func clip(of piece: MediaPiece, in timeline: Timeline) -> TimelineClip {
        var end = piece.end
        if piece.isTimeline, piece.start <= .zero, let nested = self.timeline(id: piece.assetID), end >= nested.duration {
            end = embeddedLength(of: nested)
        }
        return coveringWholeFrames(
            TimelineClip(source: piece.source, startOffset: .zero, trimStart: piece.start, trimEnd: end), in: timeline
        )
    }

    /// The clips pieces would make on a layer (not yet placed), and where
    /// the run of them lands and what moves aside; nil for an unknown asset,
    /// timeline or layer, a layer of the wrong kind for any piece, or one
    /// without room there.
    func pieceInsertion(
        _ pieces: [MediaPiece], onLayer layerID: UUID, in timelineID: UUID, at start: CMTime, mutingSound: Bool = false
    ) -> ([TimelineClip], ClipMove)? {
        guard !pieces.isEmpty, pieces.allSatisfy({ canPlace($0, in: timelineID) }),
              let timeline = timeline(id: timelineID), let layer = timeline.layer(id: layerID)
        else { return nil }
        var clips: [TimelineClip] = []
        for piece in pieces {
            var clip = clip(of: piece, in: timeline)
            if mutingSound, hasLinkedAudio(clip) { clip.soundMuted = true }
            guard self.layer(layer, accepts: clip) else { return nil }
            clips.append(clip)
        }
        if timeline.isPattern {
            // Beside other art it would give a pattern of one frame a second:
            // there it goes on a layer of its own.
            guard !timeline.isOnePicture || layer.clips.isEmpty else { return nil }
            if layer.clips.isEmpty { clips = fittedToCell(TimelineLayer(customName: nil, kind: layer.kind, clips: clips), in: timeline).clips }
        }
        if !timeline.isPattern, clips.allSatisfy(isStill), let cut = stillsCutToRoom(clips, among: layer.clips, in: timeline, at: start) { clips = cut }
        let length = clips.reduce(CMTime.zero) { CMTimeAdd($0, $1.placedDuration) }
        return insertion(
            lasting: length, frameLocked: clips.contains(where: isFrameLocked), among: layer.clips, in: timeline, at: start
        ).map { (clips, $0) }
    }

    /// The clips of a layer moving right for pieces dropped there: where
    /// each is and where it would go. Empty where nothing moves.
    func pushedByPieces(_ pieces: [MediaPiece], onLayer layerID: UUID, in timelineID: UUID, at start: CMTime) -> [UUID: PushedClip] {
        guard let (_, move) = pieceInsertion(pieces, onLayer: layerID, in: timelineID, at: start), move.push > .zero,
              let layer = timeline(id: timelineID)?.layer(id: layerID)
        else { return [:] }
        var pushed: [UUID: PushedClip] = [:]
        for clip in layer.clips where clip.startOffset >= move.pushFrom {
            pushed[clip.id] = PushedClip(from: clip.startOffset, to: CMTimeAdd(clip.startOffset, move.push))
        }
        return pushed
    }
}

extension EditingProject {
    /// The clips `addPieces(_:intoLayer:in:at:)` would make, where they
    /// would land, without changing the project; nil where it would refuse.
    /// Drawn on a layer while media is dragged over it.
    func landing(of pieces: [MediaPiece], onLayer layerID: UUID, in timelineID: UUID, at start: CMTime) -> [TimelineClip]? {
        var copy = self
        guard let ids = copy.addPieces(pieces, intoLayer: layerID, in: timelineID, at: start),
              let layer = copy.timeline(id: timelineID)?.layer(id: layerID)
        else { return nil }
        let added = Set(ids)
        return layer.clips.filter { added.contains($0.id) }
    }

    /// Puts pieces on `layerID`, if they all fit there and suit it, or on
    /// new layers of `newLayerKind` at `end` of its area, as the two
    /// `addPieces` do. Those that were `binClipIDs` of the clip bin leave it
    /// in the same step, so one Undo puts them back; none do when they
    /// couldn't be placed. Returns where the first of them went, or nil.
    mutating func placePieces(
        _ pieces: [MediaPiece], in timelineID: UUID, onLayer layerID: UUID?, at time: CMTime, newLayerKind: LayerKind? = nil,
        end: LayerEnd = .top, mutingSound: Bool = false, takingFromBin binClipIDs: [UUID] = []
    ) -> (layerID: UUID, clipID: UUID)? {
        var first: (layerID: UUID, clipID: UUID)?
        if let layerID, let clipID = addPieces(pieces, intoLayer: layerID, in: timelineID, at: time, mutingSound: mutingSound)?.first {
            first = (layerID, clipID)
        } else if let made = addPieces(pieces, intoTimeline: timelineID, at: time, kind: newLayerKind, end: end, mutingSound: mutingSound),
                  let clipID = made.clipIDs.first {
            first = (made.layerID, clipID)
        }
        if first != nil { takeFromBin(binClipIDs) }
        return first
    }

    /// Puts pieces on the timeline without a drag (Add to Timeline, E), at
    /// the playhead: as a drop there on the bottom layer of their area that
    /// takes them, or where that has no room, a new layer under it. Pieces
    /// of two areas go as one run on new bottom layers, one for each, as
    /// they do dropped together. Otherwise as `placePieces`.
    mutating func addAtPlayhead(
        _ pieces: [MediaPiece], in timelineID: UUID, at playhead: CMTime, mutingSound: Bool = false, takingFromBin binClipIDs: [UUID] = []
    ) -> (layerID: UUID, clipID: UUID)? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        // On the frame the playhead is drawn at, for sound too, which could
        // start between two.
        return placePieces(
            pieces, in: timelineID, onLayer: bottomLayer(for: pieces, in: timelineID), at: timeline.snappedToFrame(playhead),
            end: .bottom, mutingSound: mutingSound, takingFromBin: binClipIDs
        )
    }

    /// The bottom layer of the area the pieces go in by themselves, past
    /// adjustment layers, which take no footage; nil where the area has
    /// none, and for pieces of two areas, which no one layer takes.
    func bottomLayer(for pieces: [MediaPiece], in timelineID: UUID) -> UUID? {
        let kinds = Set(pieces.map { defaultLayerKind(for: $0) })
        guard kinds.count == 1 else { return nil }
        return timeline(id: timelineID)?.layers.last { kinds.contains($0.kind) && !$0.isAdjustment }?.id
    }
}
