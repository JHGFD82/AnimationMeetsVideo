import CoreMedia
import Foundation

/// Where a transition plays, in the time of the timeline its clip is on.
struct TransitionSpan: Equatable, Sendable {
    var start: CMTime
    var end: CMTime
    /// The cut it joins two clips over; nil at a clip's open end.
    var cut: CMTime?

    var duration: CMTime { CMTimeSubtract(end, start) }
    var middle: CMTime { CMTimeAdd(start, CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: 2)) }

    /// How far through it `time` is, 0 to 1; nil outside it.
    func fraction(at time: CMTime) -> Double? {
        guard duration > .zero, time >= start, time <= end else { return nil }
        return CMTimeSubtract(time, start).seconds / duration.seconds
    }

    func time(at fraction: Double) -> CMTime {
        CMTimeAdd(start, CMTimeMultiplyByFloat64(duration, multiplier: fraction.clamped(between: 0, and: 1)))
    }
}

/// How a transition joining two clips sits on their cut.
enum TransitionPlacement: String, CaseIterable, Identifiable, Sendable {
    case ends, centered, starts

    var id: Self { self }

    var name: String {
        switch self {
        case .ends: "Ends at Cut"
        case .centered: "Centered on Cut"
        case .starts: "Starts at Cut"
        }
    }

    /// The part of `duration` played before the cut.
    func lead(of duration: CMTime, frame: CMTime) -> CMTime {
        switch self {
        case .ends: return duration
        case .starts: return .zero
        case .centered:
            // On whole frames, the odd one after the cut.
            let frames = (duration.seconds / frame.seconds).rounded()
            return CMTimeMultiply(frame, multiplier: Int32((frames / 2).rounded(.down)))
        }
    }
}

extension TimelineClip {
    /// The end whose transition a designer opens on: the one picked, or
    /// the way in, or the way out. Nil with no transition of pictures.
    func designedTransition(picked: TransitionEdge? = nil) -> TransitionEdge? {
        let edges = transitions.filter { !$0.transition.kind.isAudio }.map(\.edge)
        return edges.first { $0 == picked } ?? edges.first
    }
}

extension EditingProject {
    /// Where the transition at `edge` of a clip plays, as it plays: over
    /// the cut when it joins the clip to the one before, and inside the
    /// clip otherwise. Nil when there is none.
    func transitionSpan(at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID) -> TransitionSpan? {
        guard let (clip, layer) = clipAndLayer(clipID, in: timelineID).map({ ($0.clip, $0.layer) }), clip.transition(at: edge) != nil else { return nil }
        let lead = joinedLead(of: clip, among: layer.clips)
        let inside = clip.effectiveTransitionDurations(lead: lead ?? .zero)
        switch edge {
        case .leading:
            return TransitionSpan(
                start: CMTimeSubtract(clip.startOffset, lead ?? .zero), end: CMTimeAdd(clip.startOffset, inside.leading),
                cut: lead == nil ? nil : clip.startOffset
            )
        case .trailing:
            return TransitionSpan(start: CMTimeSubtract(clip.endOffset, inside.trailing), end: clip.endOffset)
        }
    }

    /// The transition a designer opens on for a press at `time` on a clip:
    /// of those on its ends, with the one joining the next clip to it, the
    /// one that plays then, or else the nearest. Nil with no transition of
    /// pictures there.
    func designedTransition(at time: CMTime, onClip clipID: UUID, in timelineID: UUID) -> (clipID: UUID, edge: TransitionEdge)? {
        guard let (clip, layer) = clipAndLayer(clipID, in: timelineID).map({ ($0.clip, $0.layer) }) else { return nil }
        var found = clip.transitions.filter { !$0.transition.kind.isAudio }.map { (clipID: clip.id, edge: $0.edge) }
        if let next = layer.clips.first(where: { $0.startOffset == clip.endOffset }), next.transitionIn?.kind.isAudio == false,
           joinedLead(of: next, among: layer.clips) != nil {
            found.append((next.id, .leading))
        }
        func distance(_ item: (clipID: UUID, edge: TransitionEdge)) -> Double {
            guard let span = transitionSpan(at: item.edge, of: item.clipID, in: timelineID) else { return .infinity }
            return max(0, span.start.seconds - time.seconds, time.seconds - span.end.seconds)
        }
        return found.min { distance($0) < distance($1) }
    }

    /// Changes what kind a transition is where it is, keeping its length,
    /// its curve, its place on the cut and the settings both kinds have
    /// (`TransitionKind.options(replacing:)`). Dropping one from the panel
    /// (`setTransition`) may instead move a way out to the next clip.
    mutating func setTransitionKind(_ kind: TransitionKind, at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID) {
        editClip(clipID, in: timelineID) { clip in
            guard var transition = clip.transition(at: edge), transition.kind != kind, transition.kind.isAudio == kind.isAudio else { return }
            transition.options = kind.options(replacing: transition)
            transition.kind = kind
            clip.setTransition(transition, at: edge)
        }
    }

    /// Moves the start or the end of the transition at `edge` of a clip by
    /// `delta` (later when positive), the other staying where it is. One at
    /// a clip's open end has its outer end there for good.
    mutating func moveTransitionEnd(
        _ end: TransitionEdge, by delta: CMTime, ofTransitionAt edge: TransitionEdge, of clipID: UUID, in timelineID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) {
        guard let layerID = clipAndLayer(clipID, in: timelineID)?.layer.id, let span = transitionSpan(at: edge, of: clipID, in: timelineID) else { return }
        if span.cut != nil {
            applyJointEdit(.resize(end, delta), at: clipID, in: timelineID, layer: layerID, sceneTracks: sceneTracks)
        } else if end != edge {
            let duration = end == .leading ? CMTimeSubtract(span.duration, delta) : CMTimeAdd(span.duration, delta)
            setTransitionDuration(CMTimeMaximum(.zero, duration), at: edge, of: clipID, in: timelineID, layer: layerID, sceneTracks: sceneTracks)
        }
    }

    /// How the transition joining a clip to the one before sits on the cut,
    /// if it is one of the ways there are names for.
    func transitionPlacement(of clipID: UUID, in timelineID: UUID) -> TransitionPlacement? {
        guard let timeline = timeline(id: timelineID), let layer = clipAndLayer(clipID, in: timelineID)?.layer,
              let joint = joint(at: clipID, in: timelineID, layer: layer.id)
        else { return nil }
        return TransitionPlacement.allCases.first {
            Self.isSame(joint.lead, $0.lead(of: joint.transition.duration, frame: timeline.frameDuration), frame: timeline.frameDuration)
        }
    }

    /// The placements its length leaves footage for on both sides.
    func transitionPlacements(of clipID: UUID, in timelineID: UUID, sceneTracks: [UUID: ChangeScoreTrack]? = nil) -> Set<TransitionPlacement> {
        guard let timeline = timeline(id: timelineID), let layer = clipAndLayer(clipID, in: timelineID)?.layer,
              let joint = joint(at: clipID, in: timelineID, layer: layer.id, sceneTracks: sceneTracks)
        else { return [] }
        let duration = joint.transition.duration, frame = timeline.frameDuration
        return Set(TransitionPlacement.allCases.filter { placement in
            let lead = placement.lead(of: duration, frame: frame)
            guard let fit = fittedJoint(
                duration: duration, lead: lead, outgoing: joint.outgoing, incoming: joint.incoming, in: timeline, sceneTracks: sceneTracks
            ) else { return false }
            return Self.isSame(fit.lead, lead, frame: frame) && Self.isSame(fit.duration, duration, frame: frame)
        })
    }

    private static func isSame(_ a: CMTime, _ b: CMTime, frame: CMTime) -> Bool {
        CMTimeAbsoluteValue(CMTimeSubtract(a, b)).seconds < frame.seconds / 2
    }
}
