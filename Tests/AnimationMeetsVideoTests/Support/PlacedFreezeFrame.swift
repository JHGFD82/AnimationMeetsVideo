import CoreMedia
import Foundation
@testable import AnimationMeetsVideo

extension EditingProject {
    /// Adds `still` as a freeze frame and holds it where its clip shows that
    /// frame, for `length`, in the middle of the clip, with the clip's
    /// effects: what an edit with one held looks like, for tests of how it
    /// is drawn and cut.
    @discardableResult
    mutating func placeFreezeFrame(
        _ still: MediaClip, for target: FreezeFrameTarget, in timelineID: UUID, lasting length: CMTime = CMTime(value: 2, timescale: 1)
    ) -> UUID? {
        guard addFreezeFrame(still, of: target), let clip = clipAndLayer(target.clipID, in: timelineID)?.clip else { return nil }
        var freeze = TimelineClip(source: .media(still.id), startOffset: target.time, trimStart: .zero, trimEnd: length)
        freeze.effects = clip.effects
        updateLayer(target.layerID, in: timelineID) { layer in
            layer.clips.splitClip(clip.id, at: clip.sourceTime(atTimelineTime: target.time), startingSecondAt: target.time)
            layer.clips.makeRoom(for: ClipMove(start: target.time, pushFrom: target.time, push: length))
            layer.clips.append(freeze)
            layer.clips.sort { $0.startOffset < $1.startOffset }
        }
        return freeze.id
    }
}
