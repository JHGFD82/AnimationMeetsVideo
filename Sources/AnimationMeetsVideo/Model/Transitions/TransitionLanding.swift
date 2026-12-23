import CoreMedia
import Foundation

/// What dropping a transition on an end of a clip does.
enum TransitionLanding: Equatable {
    struct Placed: Equatable {
        /// The clip that gets it, and at which end: at a cut, always the
        /// incoming clip's start.
        var clipID: UUID
        var edge: TransitionEdge
        var transition: ClipTransition
        /// Where it plays on the timeline.
        var range: CMTimeRange
    }

    case placed(Placed)
    /// It can't go at this cut: neither clip has a frame to spare there.
    case noFootage(cut: CMTime)
    /// It is a transition of sound over a clip with pictures, or of
    /// pictures over one of sound alone, which takes only the other
    /// (`takes`). `time` is the end of the clip it is at.
    case wrongKind(edge: TransitionEdge, time: CMTime, takes: TransitionsTaken)
}

extension EditingProject {
    /// Where a transition dropped on one end of a clip goes, without
    /// putting it there. One already there keeps its length and curve and
    /// only changes kind; a new one is a second long, or shorter to fit
    /// beside the transition at the other end, with its kind's default
    /// curve. A clip takes those of pictures, or of sound for sound alone
    /// (`transitionsTaken`), and says so of the others; nil for a clip
    /// that takes none.
    ///
    /// Dropped where two clips on a layer meet, it joins them: it becomes
    /// the incoming clip's way in, centered on the cut as far as the spare
    /// footage beyond the two trims allows, down to a single frame (see
    /// `fittedJoint`), and can't go there without any. Given the assets'
    /// scores, that footage ends where the clips' own scenes do.
    func landing(
        ofTransition kind: TransitionKind, at edge: TransitionEdge, of clipID: UUID, in timelineID: UUID, layer layerID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> TransitionLanding? {
        guard let timeline = timeline(id: timelineID),
              let layer = timeline.layer(id: layerID),
              var clip = layer.clips.first(id: clipID)
        else {
            return nil
        }
        let taken = transitionsTaken(by: clip)
        guard taken != .none else { return nil }
        guard taken.takes(kind) else {
            return .wrongKind(edge: edge, time: edge == .leading ? clip.startOffset : clip.endOffset, takes: taken)
        }
        var edge = edge
        if edge == .trailing, let next = successor(joining: clip, among: layer.clips) {
            clip = next
            edge = .leading
        }
        let existing = clip.transition(at: edge)
        var transition = ClipTransition(
            kind: kind, duration: existing?.duration ?? ClipTransition.defaultDuration, curve: existing?.curve ?? kind.defaultCurve,
            options: existing.map { kind.options(replacing: $0) } ?? kind.defaultOptions, audioCrossfade: existing?.audioCrossfade
        )

        if edge == .leading, let previous = predecessor(joining: clip, among: layer.clips) {
            let lead = existing?.lead ?? CMTimeMultiplyByRatio(transition.duration, multiplier: 1, divisor: 2)
            guard let fit = fittedJoint(
                duration: transition.duration, lead: lead, outgoing: previous, incoming: clip, in: timeline, sceneTracks: sceneTracks
            ) else { return .noFootage(cut: clip.startOffset) }
            transition.duration = fit.duration
            transition.lead = fit.lead
            let range = CMTimeRange(start: CMTimeSubtract(clip.startOffset, fit.lead), duration: fit.duration)
            return .placed(.init(clipID: clip.id, edge: edge, transition: transition, range: range))
        }

        if existing == nil {
            let other = clip.transition(at: edge == .leading ? .trailing : .leading)?.duration ?? .zero
            let room = CMTimeSubtract(clip.placedDuration, other)
            let fitted = timeline.frameAligned(CMTimeMinimum(ClipTransition.defaultDuration, room), .down)
            transition.duration = fitted > .zero ? fitted : timeline.frameDuration
        }
        let lead = joinedLead(of: clip, among: layer.clips) ?? .zero
        clip.setTransition(transition, at: edge)
        let plays = clip.effectiveTransitionDurations(lead: lead)
        let range = edge == .leading
            ? CMTimeRange(start: clip.startOffset, duration: plays.leading)
            : CMTimeRange(start: CMTimeSubtract(clip.endOffset, plays.trailing), end: clip.endOffset)
        return .placed(.init(clipID: clip.id, edge: edge, transition: transition, range: range))
    }

    /// Brings the transitions at cuts an edit changed back within the
    /// clips' own scenes: a retime can make one use more footage, and a
    /// clip that already has a transition can be moved up to another. Each
    /// is shortened to what there is, or removed where there is none.
    /// Cuts the edit left as they were are left alone. True if any changed.
    mutating func keepTransitionsWithinScenes(after old: EditingProject, sceneTracks: [UUID: ChangeScoreTrack]) -> Bool {
        var changed = false
        let sameSensitivity = defaultSensitivity == old.defaultSensitivity
        let recut = Set(clips.filter { clip in
            !sameSensitivity || old.mediaClip(id: clip.id)?.sceneEdits != clip.sceneEdits
        }.map(\.id))
        for timeline in timelines {
            let oldTimeline = old.timeline(id: timeline.id)
            let sameFrames = oldTimeline?.frameRate == timeline.frameRate
            for layer in timeline.layers {
                let oldClips = oldTimeline?.layer(id: layer.id)?.clips ?? []
                if recut.isEmpty, sameFrames, oldClips == layer.clips { continue }
                // Looked at before the clip before each is, which is a
                // search of the layer: most cuts have no transition.
                let fadingOut = layer.clips.filter { $0.transitionOut != nil }
                for incoming in layer.clips {
                    guard incoming.transitionIn != nil || !fadingOut.isEmpty && predecessor(joining: incoming, among: fadingOut) != nil,
                          let outgoing = predecessor(joining: incoming, among: layer.clips),
                          incoming.transitionIn != nil || outgoing.transitionOut != nil
                    else { continue }
                    let isRecut = [incoming, outgoing].contains { clip in
                        if case .media(let id) = clip.source { recut.contains(id) } else { false }
                    }
                    if sameFrames, !isRecut,
                       let was = oldClips.first(id: incoming.id), let before = old.predecessor(joining: was, among: oldClips),
                       before.id == outgoing.id, was.playsTransitionsLike(incoming), before.playsTransitionsLike(outgoing) {
                        continue
                    }
                    if keepWithinScenes(outgoing, incoming, in: timeline, layer: layer.id, sceneTracks: sceneTracks) { changed = true }
                }
            }
        }
        return changed
    }

    /// `keepTransitionsWithinScenes` for the cut between two clips.
    private mutating func keepWithinScenes(
        _ outgoing: TimelineClip, _ incoming: TimelineClip, in timeline: Timeline, layer layerID: UUID,
        sceneTracks: [UUID: ChangeScoreTrack]
    ) -> Bool {
        let frame = timeline.frameDuration
        let footage = (
            outgoing: jointFootage(of: outgoing, frame: frame, sceneTracks: sceneTracks),
            incoming: jointFootage(of: incoming, frame: frame, sceneTracks: sceneTracks)
        )
        guard footage.outgoing != nil || footage.incoming != nil else { return false }
        let spare = spareFootage(outgoing: outgoing, incoming: incoming, within: footage)
        let clips = timeline.layer(id: layerID)?.clips ?? []
        // Lengths a rounding apart are the same.
        func exceeds(_ length: CMTime, _ limit: CMTime) -> Bool { CMTimeSubtract(length, limit).seconds > 0.001 }
        var outgoing = outgoing
        var changed = false

        // A way out plays the incoming clip's frames from before the cut.
        if var wayOut = outgoing.transitionOut, footage.incoming != nil {
            let plays = outgoing.effectiveTransitionDurations(lead: joinedLead(of: outgoing, among: clips) ?? .zero).trailing
            if exceeds(plays, spare.head) {
                wayOut.duration = timeline.frameAligned(spare.head, .down)
                outgoing.transitionOut = wayOut.duration >= frame ? wayOut : nil
                let kept = outgoing.transitionOut
                updateClip(outgoing.id, in: timeline.id, layer: layerID) { $0.transitionOut = kept }
                changed = true
            }
        }
        if let wayIn = incoming.transitionIn, let lead = joinedLead(of: incoming, among: clips) {
            let after = incoming.effectiveTransitionDurations(lead: lead).leading
            let reachesBack = footage.incoming != nil && exceeds(lead, spare.head)
            let reachesOn = footage.outgoing != nil && exceeds(after, spare.tail)
            if reachesBack || reachesOn {
                let fit = fittedJoint(
                    duration: wayIn.duration, lead: wayIn.lead, outgoing: outgoing, incoming: incoming, in: timeline, sceneTracks: sceneTracks
                )
                let kept = fit.map { fit in
                    var kept = wayIn
                    kept.duration = fit.duration
                    kept.lead = fit.lead
                    return kept
                }
                updateClip(incoming.id, in: timeline.id, layer: layerID) { $0.transitionIn = kept }
                changed = true
            }
        }
        return changed
    }
}

private extension TimelineClip {
    /// Whether transitions at the clip's ends play the same footage as at
    /// `other`'s, wherever the two are on the timeline.
    func playsTransitionsLike(_ other: TimelineClip) -> Bool {
        guard source == other.source, trimStart == other.trimStart, trimEnd == other.trimEnd, time == other.time,
              streams == other.streams, enabled == other.enabled
        else { return false }
        return transitionIn?.duration == other.transitionIn?.duration && transitionIn?.lead == other.transitionIn?.lead
            && transitionOut?.duration == other.transitionOut?.duration
    }
}
