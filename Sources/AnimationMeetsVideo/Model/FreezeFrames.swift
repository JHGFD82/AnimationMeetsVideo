import CoreMedia
import Foundation

// Freeze frames (docs/timeline.md, "Freeze frames"): the frame of a video
// clip at the playhead, held. The frame is written to a picture file and
// imported as a still (`FreezeFrameCapture`), so it is drawn, exported,
// replaced and trimmed as any still is; this is where it goes on the
// timeline.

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
    /// The timeline frame the freeze goes in at, on the frame grid.
    var time: CMTime
    /// The moment of the source that frame shows
    /// (`TimelineClip.shownSourceTime`), in the asset's original time.
    var sourceTime: CMTime
    /// The same, within the asset's footage: they differ for a clip that
    /// plays on past its end (`SourceFold`).
    var shownTime: CMTime
}

extension EditingProject {
    /// How long a freeze frame lasts when it is added; it can then be
    /// trimmed to any length, as any still can.
    static let freezeFrameLength = CMTime(value: 2, timescale: 1)

    /// The clip Add Freeze Frame acts on with the playhead at `time`: of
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

    /// Adds `still`, the frame `target` names, to the project and puts it
    /// on the target's layer at the target's time for `length` (to whole
    /// frames): the clip is split there, unless that is its first frame,
    /// and every clip from there on the layer moves later by the length,
    /// so the freeze plays and the clip carries on after it. The freeze
    /// keeps the clip's look, held as it was at that frame
    /// (`TimelineClip.frozen(at:)`).
    ///
    /// Returns the new clip's ID; nil, with nothing changed, when the clip
    /// has gone from there since the frame was read.
    @discardableResult
    mutating func insertFreezeFrame(
        _ still: MediaClip, for target: FreezeFrameTarget, in timelineID: UUID, lasting length: CMTime = freezeFrameLength
    ) -> UUID? {
        guard let timeline = timeline(id: timelineID),
              let clip = timeline.layer(id: target.layerID)?.clips.first(id: target.clipID),
              clip.source == .media(target.assetID),
              clip.startOffset <= target.time, target.time < clip.endOffset,
              still.kind == .image
        else { return nil }
        let length = CMTimeMaximum(timeline.frameDuration, timeline.frameAligned(length, .nearest))
        var still = still
        still.frozenFrom = FrozenFrame(assetID: target.assetID, time: target.shownTime)
        if mediaClip(id: still.id) == nil { addMedia(still) }

        var freeze = clip.frozen(at: target.sourceTime)
        freeze.source = .media(still.id)
        freeze.becomeCopy(of: clip)
        freeze.startOffset = target.time
        freeze.trimStart = .zero
        freeze.trimEnd = length
        let time = target.time
        updateLayer(target.layerID, in: timelineID) { layer in
            if time > clip.startOffset {
                layer.clips.splitClip(clip.id, at: clip.sourceTime(atTimelineTime: time), startingSecondAt: time)
            }
            layer.clips.makeRoom(for: ClipMove(start: time, pushFrom: time, push: length))
            layer.clips.append(freeze)
            layer.clips.sort { $0.startOffset < $1.startOffset }
        }
        return freeze.id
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

extension TimelineClip {
    /// A new clip with this one's look held as it is at `sourceTime`: its
    /// effects, anchor point, shutter, color and whether it is on, with
    /// every keyframed value fixed at its value then, so nothing that was
    /// animated moves while the frame is held. What else is kept in source
    /// time (text, Keyframing spans) is moved so that moment is the new
    /// clip's time zero. Its source and trim are left for the caller to
    /// set; it has no sound, speed, transitions or music of its own.
    func frozen(at sourceTime: CMTime) -> TimelineClip {
        var moved = self
        moved.shiftSourceTimes(by: CMTimeMultiply(sourceTime, multiplier: -1))
        var clip = TimelineClip(source: source, startOffset: startOffset, trimStart: .zero, trimEnd: .zero)
        clip.anchorPoint = moved.anchorPoint.held(at: .zero)
        clip.effects = moved.effects.map { $0.held(at: .zero) }
        clip.shutter = shutter
        clip.color = color
        clip.enabled = enabled
        clip.followsMusic = followsMusic
        return clip
    }
}

extension Effect {
    /// The effect with each of its controls, and its text's variations,
    /// fixed at its value at `time`.
    func held(at time: CMTime) -> Effect {
        var effect = self
        for c in effect.controls.indices {
            effect.controls[c].number = effect.controls[c].number.held(at: time)
        }
        if effect.text != nil {
            for v in effect.text!.variations.indices {
                effect.text!.variations[v].value = effect.text!.variations[v].value.held(at: time)
            }
        }
        return effect
    }
}

extension AnimatedValue {
    /// The value at `time`, with no keyframes.
    func held(at time: CMTime) -> AnimatedValue {
        AnimatedValue(value(at: time))
    }
}
