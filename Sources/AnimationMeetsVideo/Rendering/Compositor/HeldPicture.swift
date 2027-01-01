import CoreMedia
import Foundation

// A picture that holds still: a freeze frame, a title, a shape. Two moments
// of it are one picture, so a scrub over it needs no frame drawn, sought or
// kept but the first (docs/rendering.md, "Over a still").

extension LayeredInstruction {
    /// Whether the frame at `time` is made of stills and drawings alone, and
    /// none of it is changing then: a frame drawn without decoding any
    /// footage, and the same picture as those round it. `values` are the
    /// project's clips as they are now (`LiveValues`).
    func holdsStill(at time: CMTime, values: [UUID: TimelineClip]?) -> Bool {
        clips.allSatisfy(\.readsNoFootage) && valued(values).allSatisfy { !$0.isChanging(at: time) }
    }

    /// Whether the frames at `a` and `b` are the same picture, as far as can
    /// be told without drawing them: false when in doubt.
    func showsOnePicture(at a: CMTime, and b: CMTime, values: [UUID: TimelineClip]?) -> Bool {
        guard timeRange.containsTime(a), timeRange.containsTime(b), clips.allSatisfy(\.readsNoFootage) else { return false }
        return valued(values).allSatisfy { $0.isDrawnAlike(at: a, and: b) }
    }

    private func valued(_ values: [UUID: TimelineClip]?) -> [DrawClip] {
        guard let values else { return clips }
        return clips.map { $0.withValues(from: values) ?? $0 }
    }
}

extension DrawClip {
    /// The clips in it, its mask's and those its effects take included.
    private var everyDrawn: [DrawClip] {
        everyClip.flatMap { clip in
            [clip] + clip.inputs.values.flatMap { input -> [DrawClip] in
                if case .group(let group) = input { group.children.flatMap(\.everyDrawn) } else { [] }
            }
        }
    }

    /// Whether nothing in it is read from a track, nor drawn from more than
    /// the moment shown (trails, feedback).
    fileprivate var readsNoFootage: Bool {
        everyDrawn.allSatisfy { clip in
            if clip.inputs.values.contains(where: { if case .track = $0 { true } else { false } }) { return false }
            guard case .media(let media) = clip.content else { return true }
            return media.still != nil && media.trails.isEmpty && media.moments.isEmpty && media.ahead == nil
        }
    }

    /// Where it changes from frame to frame. Motion blur draws a clip from
    /// moments round the one shown, so a frame either side changes too.
    private var movingRanges: [CMTimeRange] {
        var ranges = animatedRanges
        if case .group(let group) = content, let pattern = group.pattern { ranges += pattern.animatedRanges }
        guard stack.shutter.motionBlur != nil else { return ranges }
        return ranges.map {
            CMTimeRange(start: CMTimeSubtract($0.start, stack.frameDuration), end: CMTimeAdd($0.end, stack.frameDuration))
        }
    }

    fileprivate func isChanging(at time: CMTime) -> Bool {
        everyDrawn.contains { clip in clip.movingRanges.contains { $0.containsTime(time) } }
    }

    fileprivate func isDrawnAlike(at a: CMTime, and b: CMTime) -> Bool {
        everyDrawn.allSatisfy { clip in
            !clip.movingRanges.contains { $0.containsTime(a) || $0.containsTime(b) }
                && clip.stack.resolve(atRoot: a) == clip.stack.resolve(atRoot: b)
        }
    }
}
