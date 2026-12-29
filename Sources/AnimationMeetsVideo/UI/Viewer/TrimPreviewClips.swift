import CoreMedia
import Foundation

/// Which frames the trim preview shows of a timeline's clips. Only clips
/// with pictures from a file, and nested timelines, have any; a nested
/// timeline's are its own, timed in its frames.
@MainActor
struct TrimPreviewClips {
    let project: EditingProject
    let timeline: Timeline
    /// A nested timeline as pictures; nil for one there is none of.
    let preview: (UUID) -> TimelinePreview?

    /// The first and last frames a clip plays; nil for one without.
    func ends(of clip: TimelineClip) -> (first: TrimPreviewFrame, last: TrimPreviewFrame)? {
        let finalFrame = CMTimeMaximum(clip.trimStart, CMTimeSubtract(clip.trimEnd, timeline.frameDuration))
        // Backwards, the clip starts on its trim's last frame.
        let (first, last) = clip.isReversed ? (finalFrame, clip.trimStart) : (clip.trimStart, finalFrame)
        switch clip.source {
        case .media(let mediaID):
            guard let media = project.mediaClip(id: mediaID), media.kind == .video, let url = media.url else { return nil }
            let fold = clip.sourceFold(in: media)
            func frame(_ time: CMTime) -> TrimPreviewFrame {
                TrimPreviewFrame(source: .file(url), time: media.fileTime(forSourceTime: fold?.nearest(time) ?? time), label: time)
            }
            return (frame(first), frame(last))
        case .timeline(let nestedID):
            guard let preview = preview(nestedID) else { return nil }
            // A pattern's picture there, which goes on past its end.
            let fold = project.sourceFold(of: clip), isStill = project.isStillPattern(clip)
            let rate = project.timeline(id: nestedID)?.frameRate
            func frame(_ time: CMTime) -> TrimPreviewFrame {
                TrimPreviewFrame(source: .timeline(preview), time: isStill ? .zero : fold?.nearest(time) ?? time, label: time, labelFrameRate: rate)
            }
            return (frame(first), frame(last))
        default:
            return nil
        }
    }

    /// The timeline's own first and last frames, to judge how it loops; nil
    /// for an empty one, or one that is a single picture.
    func ownEnds() -> (first: TrimPreviewFrame, last: TrimPreviewFrame)? {
        guard timeline.duration > .zero, !timeline.isOnePicture, let preview = preview(timeline.id) else { return nil }
        let last = CMTimeMaximum(.zero, CMTimeSubtract(timeline.duration, timeline.frameDuration))
        func frame(_ time: CMTime) -> TrimPreviewFrame {
            TrimPreviewFrame(source: .timeline(preview), time: time, label: time, labelFrameRate: timeline.frameRate)
        }
        return (frame(.zero), frame(last))
    }
}

extension TrimPreviewModel {
    /// Shows a clip's first and last frames, or the one at the edge being
    /// trimmed; nothing for a clip without.
    func show(_ ends: (first: TrimPreviewFrame, last: TrimPreviewFrame)?, frames: TrimPreviewFrames = .both) {
        guard let ends else { return clear() }
        show(
            ends.first.source, first: ends.first.time, last: ends.last.time, labelFirst: ends.first.label, labelLast: ends.last.label,
            labelFrameRate: ends.first.labelFrameRate, frames: frames
        )
    }
}
