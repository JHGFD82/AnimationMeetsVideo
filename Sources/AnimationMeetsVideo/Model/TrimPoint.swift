import CoreMedia
import Foundation

/// The start or the end of the part of its source a clip plays, as the
/// inspector's Trim shows them: moments of the source, whichever way the
/// clip plays it.
enum TrimPoint: CaseIterable {
    case `in`, out

    var name: String { self == .in ? "In" : "Out" }

    func time(of clip: TimelineClip) -> CMTime { self == .in ? clip.trimStart : clip.trimEnd }

    /// The same, to the nearest of the timeline's frames.
    func frames(of clip: TimelineClip, in timeline: Timeline) -> Int {
        let frames = (time(of: clip).seconds / timeline.frameDuration.seconds).rounded()
        return frames.isFinite ? Int(frames) : 0
    }

    /// The edge of the clip on the timeline that is this end of its trim:
    /// backwards, a clip starts at its out point.
    fileprivate func isLeading(in clip: TimelineClip) -> Bool { (self == .in) != clip.isReversed }
}

extension EditingProject {
    /// Trims the clip so that `point` is `frames` of the timeline's frames
    /// into its source, or as near as its footage, its neighbors and its
    /// shortest length allow (`trimClipStart`, `trimClipEnd`). A looped
    /// clip is left alone: its trims aren't its edges.
    mutating func setTrimPoint(
        _ point: TrimPoint, of id: UUID, in timelineID: UUID, layer layerID: UUID, toFrame frames: Int,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let timeline = timeline(id: timelineID), let clip = timeline.layer(id: layerID)?.clips.first(id: id) else { return }
        // Shown to the nearest frame, a point between two would otherwise
        // move by being entered again as it is.
        guard frames != point.frames(of: clip, in: timeline) else { return }
        trim(point, of: clip, in: timelineID, layer: layerID, to: CMTimeMultiply(timeline.frameDuration, multiplier: Int32(clamping: frames)), sceneTracks: sceneTracks)
    }

    /// Moves `point` a frame of the timeline later in its source, or
    /// earlier. One on the timeline, not in the source: at 200% half as
    /// much would round back to the frame the edge is on.
    mutating func stepTrimPoint(
        _ point: TrimPoint, of id: UUID, in timelineID: UUID, layer layerID: UUID, later: Bool,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let timeline = timeline(id: timelineID), let clip = timeline.layer(id: layerID)?.clips.first(id: id) else { return }
        let edge = point.isLeading(in: clip) ? clip.startOffset : clip.endOffset
        // Backwards, later in the source is earlier on the timeline.
        let step = CMTimeMultiply(timeline.frameDuration, multiplier: later != clip.isReversed ? 1 : -1)
        trim(point, of: clip, in: timelineID, layer: layerID, to: clip.sourceTime(atTimelineTime: CMTimeAdd(edge, step)), sceneTracks: sceneTracks)
    }

    private mutating func trim(
        _ point: TrimPoint, of clip: TimelineClip, in timelineID: UUID, layer layerID: UUID, to source: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]?
    ) {
        guard clip.loop == nil else { return }
        if point.isLeading(in: clip) {
            trimClipStart(clip.id, in: timelineID, layer: layerID, to: source, sceneTracks: sceneTracks)
        } else {
            trimClipEnd(clip.id, in: timelineID, layer: layerID, to: source, sceneTracks: sceneTracks)
        }
    }
}
