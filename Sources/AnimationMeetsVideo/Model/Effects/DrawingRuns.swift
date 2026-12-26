import CoreMedia
import Foundation

/// A clip's drawings told apart a frame at a time, from its first: footage
/// animated on twos or threes holds each for several. A frame is compared
/// with the first of the drawing it may belong to, as
/// `MaskPicture.nextDrawing` does, so a slow pan counts as another once it
/// has gone far enough.
struct DrawingRuns: Equatable, Sendable {
    /// The time of each one's first frame, in order.
    private(set) var starts: [CMTime] = []
    /// The brightness of the last one's first frame (`MaskPicture.small`).
    private var first: [Double] = []

    /// Takes the next frame, and says whether it begins a drawing.
    mutating func add(_ small: [Double], at time: CMTime) -> Bool {
        guard starts.isEmpty || MaskPicture.difference(first, small) >= SubjectMaskMaker.Drawings.same else { return false }
        starts.append(time)
        first = small
        return true
    }
}

extension TimelineClip {
    /// Where a drawing is in the clip's source, which runs the other way in
    /// a clip that is reversed: `start` is its first frame on the timeline
    /// and `next` the first of the one after it, nil for none. `shows` is
    /// the timeline's frame that shows `from`. Nil for `to` is the clip's
    /// end.
    func sourceSpan(ofDrawingFrom start: CMTime, to next: CMTime?, frame: CMTime) -> (shows: CMTime, from: CMTime, to: CMTime?) {
        func shown(_ time: CMTime) -> CMTime { shownSourceTime(atTimelineTime: time, frame: frame) }
        guard isReversed else { return (start, shown(start), next.map(shown)) }
        let before = CMTimeSubtract(start, frame)
        let last = CMTimeSubtract(next ?? endOffset, frame)
        return (last, shown(last), before < startOffset ? nil : shown(before))
    }

    /// Whether `part`, a drawn mask, has a keyframe of its shape within
    /// that drawing.
    func hasShape(_ part: Effect, ofItsOwnFrom start: CMTime, to next: CMTime?, frame: CMTime) -> Bool {
        let span = sourceSpan(ofDrawingFrom: start, to: next, frame: frame)
        // A saved time may be a hair off the one worked out here.
        let slack = CMTime(value: 1, timescale: 1000)
        let from = CMTimeSubtract(span.from, slack), to = CMTimeSubtract(span.to ?? trimEnd, slack)
        return part.controls.contains { control in
            part.isMaskShape(control) && control.number.keyframes.contains { $0.time >= from && $0.time < to }
        }
    }
}
