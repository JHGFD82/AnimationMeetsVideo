import CoreMedia
import Foundation

/// Times in a timeline that dragged edges and the playhead snap to: clip
/// and section edges, markers, the playhead, the start, and beats.
struct SnapTargets: Equatable {
    struct Target: Equatable {
        var time: CMTime
        /// The clip or section whose edge this is, so it doesn't snap to itself.
        var ownerID: UUID?
        /// A beat marker, which a cut takes the frame of (`framing`).
        var isBeat = false
        /// A marker the person put there (`TimelineMarker`).
        var isMarker = false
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
    /// the edges and markers of `excluding`; with `ownMarkers`, only its
    /// edges, for what leaves its markers where they are: a trim or the
    /// blade, which can so be put on one. `together` are others moving
    /// with it, left out as well.
    ///
    /// `framed` is for what lands on the timeline's frames (a clip with
    /// pictures, the blade through one, the playhead, the loop, sections):
    /// a beat then gives the start of the frame it goes on (`framing`), the
    /// one its triangle in the ruler points to, rather than being left to
    /// the frame grid, which rounds to the nearest. Audio isn't framed, and
    /// lands on the beat itself.
    func nearest(
        to time: CMTime, within tolerance: CMTime, excluding ownerID: UUID? = nil, together: Set<UUID> = [], ownMarkers: Bool = false,
        framed: Bool = false
    ) -> CMTime? {
        var best: (target: Target, distance: Double)?
        let live = playhead?.time.map { [Target(time: $0, ownerID: nil)] } ?? []
        for target in targets + live where ownerID == nil || target.ownerID != ownerID || (ownMarkers && target.isMarker) {
            if let owner = target.ownerID, together.contains(owner) { continue }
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
    /// of its ends, or of its `marks` (its markers, from its start), is
    /// nearest a target snaps to it, and that target (`framed` as `nearest`
    /// takes it). At the same distance the start goes first, then the end.
    func snappedStart(
        _ start: CMTime,
        duration: CMTime,
        marks: [CMTime] = [],
        within tolerance: CMTime,
        excluding ownerID: UUID? = nil,
        framed: Bool = false
    ) -> (start: CMTime, target: CMTime)? {
        var best: (offset: CMTime, target: CMTime, distance: Double)?
        for offset in [.zero, duration] + marks {
            let time = CMTimeAdd(start, offset)
            guard let target = nearest(to: time, within: tolerance, excluding: ownerID, framed: framed) else { continue }
            let distance = abs(CMTimeSubtract(target, time).seconds)
            if distance < best?.distance ?? .infinity { best = (offset, target, distance) }
        }
        guard let best else { return nil }
        if best.offset == .zero { return (best.target, best.target) }
        // Not before zero, unless it starts there already, as the
        // project's music can in a nested timeline.
        return (CMTimeMaximum(CMTimeMinimum(.zero, start), CMTimeSubtract(best.target, best.offset)), best.target)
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
    /// start and end, the markers on any of them, `playhead`
    /// when given, and `markers` (the beats shown), with the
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
        targets += (timeline?.placedMarkers() ?? []).map { SnapTargets.Target(time: $0.time, ownerID: $0.snapOwnerID, isMarker: true) }
        if let playhead { targets.append(SnapTargets.Target(time: playhead, ownerID: nil)) }
        targets += markers.map { SnapTargets.Target(time: $0, ownerID: nil, isBeat: true) }
        return SnapTargets(targets: targets, frame: timeline?.frameDuration, framing: beatFraming, playhead: live)
    }
}
