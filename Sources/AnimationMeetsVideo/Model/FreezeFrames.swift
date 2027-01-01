import CoreMedia
import Foundation

// Freeze frames (docs/timeline.md, "Freeze frames"): the frame of a video
// clip at the playhead, as a still among the project's assets. The frame is
// written to a picture file and imported (`FreezeFrameCapture`), so it is
// placed, drawn, exported, replaced and trimmed as any still is; this is
// which frame, and what is known of it.

/// The frame of video a freeze frame's still is: what is known of that
/// frame, its subject's matte, is so of the still.
struct FrozenFrame: Equatable, Sendable {
    /// The video it was read from.
    var assetID: UUID
    /// When in the video, in original time.
    var time: CMTime
}

/// The clip a freeze frame is made from, and where.
struct FreezeFrameTarget: Equatable {
    var layerID: UUID
    var clipID: UUID
    var assetID: UUID
    /// The timeline frame that shows it, on the frame grid.
    var time: CMTime
    /// The moment of the source that frame shows
    /// (`TimelineClip.shownSourceTime`), in the asset's original time.
    var sourceTime: CMTime
    /// The same, within the asset's footage: they differ for a clip that
    /// plays on past its end (`SourceFold`).
    var shownTime: CMTime
}

/// What a freeze frame is made of.
enum FreezeFrameSource: Equatable {
    /// A frame of a video file, as it is in the file.
    case footage(FreezeFrameTarget)
    /// All that a timeline shows at a time, drawn as the viewer draws it;
    /// or `overNothing`, as a clip of it does, see-through where it shows
    /// nothing.
    case timeline(UUID, time: CMTime, overNothing: Bool = false)
    /// The shapes or text of one clip, drawn by themselves where they are
    /// on their timeline, around them nothing.
    case shape(UUID, in: UUID, time: CMTime)
}

extension EditingProject {
    /// The clips of a timeline that show something, which a freeze frame of
    /// it can be made where any is: all but adjustments, which have no
    /// picture of their own, sound, and clips turned off or hidden.
    func freezableClips(in timeline: Timeline) -> [TimelineClip] {
        timeline.layers.filter { !$0.isHidden && !$0.isAdjustment }.flatMap(\.clips).filter { clip in
            clip.enabled && clip.source != .adjustment && playsVideo(clip)
        }
    }

    /// What Add Freeze Frame keeps with the playhead at `time`: everything
    /// the timeline shows there, whatever is selected. Where that is one
    /// clip's footage and nothing done to it, the frame of its file, at the
    /// file's own size, which a Subject Mask still knows. Nil where nothing
    /// shows.
    func freezeFrameSource(in timelineID: UUID, at time: CMTime) -> FreezeFrameSource? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        let frame = timeline.snappedToFrame(time)
        let shown = freezableClips(in: timeline).filter { $0.startOffset <= frame && frame < $0.endOffset }
        guard let first = shown.first else { return nil }
        if shown.count == 1, showsFootageAlone(first, at: frame, in: timeline),
           let target = freezeFrameTarget(in: timelineID, at: frame, selected: [first.id]) {
            return .footage(target)
        }
        return .timeline(timelineID, time: frame)
    }

    /// Whether `clip`'s picture at `frame` is its file's, with nothing done
    /// to it: no effects, mask, blended frames or trails, nor a transition
    /// that could be on there, and nothing adjusting the layer.
    private func showsFootageAlone(_ clip: TimelineClip, at frame: CMTime, in timeline: Timeline) -> Bool {
        guard timeline.pattern == nil, let layer = timeline.layers.first(where: { $0.clips.contains { $0.id == clip.id } }), layer.mask == nil,
              !timeline.layers.contains(where: { $0.isAdjustment && !$0.isHidden && $0.clips.contains { $0.enabled && $0.startOffset <= frame && frame < $0.endOffset } })
        else { return false }
        // Transitions on a cut run on into the clip beside them.
        let near = layer.clips.filter { $0.id == clip.id || $0.endOffset == clip.startOffset || $0.startOffset == clip.endOffset }
        return !clip.effects.contains(where: \.enabled) && clip.shutter == ClipShutter()
            && clip.time.frameBlending == .off && clip.time.echo == nil
            && near.allSatisfy { $0.transitionIn == nil && $0.transitionOut == nil }
    }

    /// What Add Freeze Frame in the menu of a clip keeps with the playhead
    /// at `time`: that clip alone, without its effects, so the still can be
    /// given them or others. Nil with the playhead off it, or for a clip
    /// with nothing to freeze (`canFreeze`).
    func freezeFrameSource(ofClip clipID: UUID, in timelineID: UUID, at time: CMTime) -> FreezeFrameSource? {
        guard let timeline = timeline(id: timelineID), let clip = clipAndLayer(clipID, in: timelineID)?.clip, canFreeze(clip) else { return nil }
        let frame = timeline.snappedToFrame(time)
        guard clip.startOffset <= frame, frame < clip.endOffset else { return nil }
        switch clip.source {
        case .media:
            return freezeFrameTarget(in: timelineID, at: frame, selected: [clipID]).map(FreezeFrameSource.footage)
        case .timeline(let nestedID):
            guard let nested = self.timeline(id: nestedID) else { return nil }
            let source = clip.shownSourceTime(atTimelineTime: frame, frame: timeline.frameDuration)
            guard let shown = sourceFold(of: clip).map({ $0.time(source) }) ?? source else { return nil }
            let last = CMTimeMaximum(.zero, CMTimeSubtract(nested.duration, nested.frameDuration))
            return .timeline(nestedID, time: nested.snappedToFrame(CMTimeMinimum(CMTimeMaximum(.zero, shown), last)), overNothing: true)
        case .graphic:
            return .shape(clipID, in: timelineID, time: frame)
        case .adjustment:
            return nil
        }
    }

    /// Whether a freeze frame can be made of `clip` by itself: video,
    /// a nested timeline or shapes. A still is one already.
    func canFreeze(_ clip: TimelineClip) -> Bool {
        guard clip.source != .adjustment, playsVideo(clip) else { return false }
        if case .media(let id) = clip.source { return mediaClip(id: id)?.kind == .video }
        return true
    }

    /// The clip whose footage a freeze frame is made from with the playhead at `time`: of
    /// the clips that play footage from a video file at that frame, a
    /// selected one when `selected` names any (as a split at the playhead
    /// picks), otherwise the one on the topmost layer. A clip open in the
    /// motion designer (`locked`) is never taken. Nil when there is none.
    func freezeFrameTarget(in timelineID: UUID, at time: CMTime, selected: Set<UUID>, locked: Set<UUID> = []) -> FreezeFrameTarget? {
        guard let timeline = timeline(id: timelineID) else { return nil }
        let frame = timeline.snappedToFrame(time)
        for layer in timeline.layers {
            for clip in layer.clips where clip.startOffset <= frame && frame < clip.endOffset {
                guard selected.isEmpty || selected.contains(clip.id), !locked.contains(clip.id),
                      case .media(let assetID) = clip.source, let media = mediaClip(id: assetID),
                      media.kind == .video, clip.streams != .audio
                else { continue }
                let sourceTime = clip.shownSourceTime(atTimelineTime: frame, frame: timeline.frameDuration)
                // Stopped, it shows nothing to freeze.
                guard let shown = clip.sourceFold(in: media).map({ $0.time(sourceTime) }) ?? sourceTime else { continue }
                return FreezeFrameTarget(
                    layerID: layer.id, clipID: clip.id, assetID: assetID, time: frame,
                    sourceTime: sourceTime, shownTime: shown
                )
            }
        }
        return nil
    }

    /// Whether the clip repeats a single frame: a still, in all but name.
    func loopsOneFrame(_ clip: TimelineClip, in timeline: Timeline) -> Bool {
        clip.loop != nil && canFreeze(clip) && clip.placedIteration < CMTimeMultiplyByRatio(timeline.frameDuration, multiplier: 3, divisor: 2)
    }

    /// Has a clip that loops one frame play `still`, that frame, in place of
    /// it, for as long and with its effects as they were. False, changing
    /// nothing, where it is no longer the `loop` the still was made of.
    mutating func freezeLoop(_ loop: TimelineClip, in timelineID: UUID, as still: MediaClip, from source: FreezeFrameSource) -> Bool {
        guard let timeline = timeline(id: timelineID), let clip = clipAndLayer(loop.id, in: timelineID)?.clip,
              clip.source == loop.source, clip.loop == loop.loop, loopsOneFrame(clip, in: timeline)
        else { return false }
        if case .footage(let target) = source {
            guard addFreezeFrame(still, of: target) else { return false }
        } else {
            addFreezeFrame(still)
        }
        editClip(clip.id, in: timelineID) { frozen in
            // Its keyframes stay where they are on the timeline.
            frozen.moveSourceTimes { CMTimeSubtract(clip.timelineTime(forSourceTime: $0), clip.startOffset) }
            frozen.source = .media(still.id)
            frozen.trimStart = .zero
            frozen.trimEnd = clip.placedDuration
            frozen.loop = nil
            frozen.afterItsEnd = nil
            frozen.streams = .videoAndAudio
            frozen.time = ClipTime()
            frozen.time.echo = clip.time.echo
        }
        return true
    }

    /// Adds `still`, a picture of what a timeline showed, to the project's
    /// assets.
    mutating func addFreezeFrame(_ still: MediaClip) {
        guard still.kind == .image, mediaClip(id: still.id) == nil else { return }
        var still = still
        still.isFreezeFrame = true
        addMedia(still)
    }

    /// Adds `still`, the frame `target` names, to the project's assets,
    /// knowing which frame of which video it is. No timeline changes: a
    /// held frame put in pushed all that came after it later, and where it
    /// goes and for how long is for the person to say.
    ///
    /// False, with nothing changed, when the video has gone from the
    /// project since the frame was read.
    @discardableResult
    mutating func addFreezeFrame(_ still: MediaClip, of target: FreezeFrameTarget) -> Bool {
        addFreezeFrame(still, from: FrozenFrame(assetID: target.assetID, time: target.shownTime))
    }

    /// The same of a frame picked in the scene splitter, on no timeline.
    @discardableResult
    mutating func addFreezeFrame(_ still: MediaClip, from frame: FrozenFrame) -> Bool {
        guard still.kind == .image, mediaClip(id: frame.assetID) != nil, mediaClip(id: still.id) == nil else { return false }
        var still = still
        still.frozenFrom = frame
        still.isFreezeFrame = true
        addMedia(still)
        return true
    }

    /// The video `still`, a freeze frame's, was read from, and which frame
    /// of its file it is, as mattes are numbered (`SubjectMaskStore`).
    /// `rate` is for a video whose own isn't known. Nil for any other
    /// picture, and once the video has left the project.
    func frozenFrame(of still: MediaClip, rate: Double) -> (video: MediaClip, url: URL, frameSeconds: Double, frame: Int)? {
        guard still.kind == .image, let from = still.frozenFrom,
              let video = mediaClip(id: from.assetID), video.kind == .video, let url = video.url
        else { return nil }
        let frameSeconds = Timeline.frameDuration(for: video.frameRate > 0 ? video.frameRate : rate).seconds
        let frame = SubjectMaskStore.frame(at: video.fileTime(forSourceTime: from.time).seconds, frameDuration: frameSeconds)
        return (video, url, frameSeconds, frame)
    }
}
