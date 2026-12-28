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

extension EditingProject {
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

    /// Adds `still`, the frame `target` names, to the project's assets,
    /// knowing which frame of which video it is. No timeline changes: a
    /// held frame put in pushed all that came after it later, and where it
    /// goes and for how long is for the person to say.
    ///
    /// False, with nothing changed, when the video has gone from the
    /// project since the frame was read.
    @discardableResult
    mutating func addFreezeFrame(_ still: MediaClip, of target: FreezeFrameTarget) -> Bool {
        guard still.kind == .image, mediaClip(id: target.assetID) != nil, mediaClip(id: still.id) == nil else { return false }
        var still = still
        still.frozenFrom = FrozenFrame(assetID: target.assetID, time: target.shownTime)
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
