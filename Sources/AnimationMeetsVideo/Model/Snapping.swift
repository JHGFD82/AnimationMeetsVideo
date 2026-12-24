import CoreMedia
import Foundation

/// Times in a timeline that dragged edges and the playhead snap to: clip
/// and section edges, the playhead, the start, and beat markers.
struct SnapTargets: Equatable {
    struct Target: Equatable {
        var time: CMTime
        /// The clip or section whose edge this is, so it doesn't snap to itself.
        var ownerID: UUID?
        /// A beat marker, which a cut takes the frame of (`framing`).
        var isBeat = false
    }

    var targets: [Target]
    /// The timeline's frame length, for `framed` snaps to beats.
    var frame: CMTime?
    /// Which frame `framed` snaps put a beat on: the project's.
    var framing = BeatFraming()
    /// The playhead, read as a drag snaps rather than kept in `targets`.
    /// Timeline rows compare their targets to skip redrawing, and a
    /// playhead among them made every row redraw each time it moved. Not
    /// compared: the same object always reads where the playhead is now.
    var playhead: LivePlayhead?

    init(targets: [Target], frame: CMTime? = nil, framing: BeatFraming = BeatFraming(), playhead: LivePlayhead? = nil) {
        self.targets = targets
        self.frame = frame
        self.framing = framing
        self.playhead = playhead
    }

    static func == (lhs: SnapTargets, rhs: SnapTargets) -> Bool {
        lhs.targets == rhs.targets && lhs.frame == rhs.frame && lhs.framing == rhs.framing && lhs.playhead === rhs.playhead
    }

    /// The target nearest `time` no more than `tolerance` away, leaving out
    /// the edges of `excluding`.
    ///
    /// `framed` is for what lands on the timeline's frames (a clip with
    /// pictures, the blade through one, the playhead, the loop, sections):
    /// a beat then gives the start of the frame it goes on (`framing`), the
    /// one its triangle in the ruler points to, rather than being left to
    /// the frame grid, which rounds to the nearest. Audio isn't framed, and
    /// lands on the beat itself.
    func nearest(to time: CMTime, within tolerance: CMTime, excluding ownerID: UUID? = nil, framed: Bool = false) -> CMTime? {
        var best: (target: Target, distance: Double)?
        let live = playhead?.time.map { [Target(time: $0, ownerID: nil)] } ?? []
        for target in targets + live where ownerID == nil || target.ownerID != ownerID {
            let distance = abs(CMTimeSubtract(target.time, time).seconds)
            guard distance <= tolerance.seconds, distance < (best?.distance ?? .infinity) else { continue }
            best = (target, distance)
        }
        guard let target = best?.target else { return nil }
        if framed, target.isBeat, let frame, frame.isNumeric, frame > .zero {
            return framing.frameTime(of: target.time, toFramesOf: frame)
        }
        return target.time
    }

    /// Where a span of `duration` starting at `start` lands when whichever
    /// of its ends is nearer a target snaps to it, and that target
    /// (`framed` as `nearest` takes it).
    func snappedStart(
        _ start: CMTime,
        duration: CMTime,
        within tolerance: CMTime,
        excluding ownerID: UUID? = nil,
        framed: Bool = false
    ) -> (start: CMTime, target: CMTime)? {
        let end = CMTimeAdd(start, duration)
        let byStart = nearest(to: start, within: tolerance, excluding: ownerID, framed: framed)
        let byEnd = nearest(to: end, within: tolerance, excluding: ownerID, framed: framed)
        let startDistance = byStart.map { abs(CMTimeSubtract($0, start).seconds) } ?? .infinity
        let endDistance = byEnd.map { abs(CMTimeSubtract($0, end).seconds) } ?? .infinity
        if let byStart, startDistance <= endDistance {
            return (byStart, byStart)
        }
        if let byEnd {
            // Not before zero, unless it starts there already, as the
            // project's music can in a nested timeline.
            return (CMTimeMaximum(CMTimeMinimum(.zero, start), CMTimeSubtract(byEnd, duration)), byEnd)
        }
        return nil
    }
}

/// Where the playhead is, for snapping, kept where SwiftUI doesn't watch
/// it (see `SnapTargets.playhead`). Its owner brings it up to date as it
/// redraws.
final class LivePlayhead {
    /// Read as a drag snaps, when set: where the playhead is without its
    /// owner having to bring `time` up to date.
    var source: (() -> CMTime)?
    private var stored: CMTime?

    var time: CMTime? {
        get { source?() ?? stored }
        set { stored = newValue }
    }
}

/// What edges snap to, kept where SwiftUI doesn't watch it. A row that
/// isn't redrawn when another layer's clips move reads it as a drag snaps,
/// from its owner, who brings it up to date as it redraws.
final class LiveSnapTargets {
    var targets: SnapTargets?
}

extension EditingProject {
    /// What edges and the playhead snap to in a timeline: its start, every
    /// clip's start, end and loop points on every layer, every section's
    /// start and end, `playhead`
    /// when given, and `markers` (the beat markers shown), with the
    /// timeline's frame length for `framed` snaps to them. `live` is a
    /// playhead read as a drag snaps instead.
    func snapTargets(in timelineID: UUID, playhead: CMTime?, live: LivePlayhead? = nil, markers: [CMTime]) -> SnapTargets {
        var targets = [SnapTargets.Target(time: .zero, ownerID: nil)]
        let timeline = timeline(id: timelineID)
        for layer in timeline?.layers ?? [] {
            for clip in layer.clips {
                targets.append(SnapTargets.Target(time: clip.startOffset, ownerID: clip.id))
                targets.append(SnapTargets.Target(time: clip.endOffset, ownerID: clip.id))
                targets += clip.loopPoints().map { SnapTargets.Target(time: $0, ownerID: clip.id) }
            }
        }
        for section in timeline?.sections ?? [] {
            targets.append(SnapTargets.Target(time: section.start, ownerID: section.id))
            targets.append(SnapTargets.Target(time: section.end, ownerID: section.id))
        }
        if let playhead { targets.append(SnapTargets.Target(time: playhead, ownerID: nil)) }
        targets += markers.map { SnapTargets.Target(time: $0, ownerID: nil, isBeat: true) }
        return SnapTargets(targets: targets, frame: timeline?.frameDuration, framing: beatFraming, playhead: live)
    }
}
