import CoreMedia

/// Where a graph lets keyframes be set. Keyframes outside the clip don't
/// play, but the value still runs to them and from them, so a move can
/// start before a clip or end after it (docs/keyframing-effects.md, "Past
/// the clip's ends").
enum KeyframeReach {
    /// The clip's frames and the first one after: the Keyframe Designer.
    case clip
    /// The timeline, from its start on: the graph editors' windows.
    case timeline
    /// Before the timeline's start too: the Keyframe Designer with Past
    /// Clip Ends on.
    case anywhere
}

extension ParameterTimeAxis {
    /// The first and last times, in the parameter's own, that `reach` lets
    /// a keyframe be set at. A layer's have no clip, and start with the
    /// timeline.
    func settable(_ reach: KeyframeReach, in timeline: Timeline) -> (lower: CMTime, upper: CMTime) {
        guard let clip else { return (.zero, .positiveInfinity) }
        switch reach {
        case .anywhere:
            return (.negativeInfinity, .positiveInfinity)
        case .timeline:
            // A clip played backwards has the timeline's start last.
            let start = keyTime(atTimeline: .zero)
            return clip.isReversed ? (.negativeInfinity, start) : (start, .positiveInfinity)
        case .clip:
            let a = keyTime(atTimeline: timeline.snappedToFrame(clip.startOffset))
            let b = keyTime(atTimeline: timeline.snappedToFrame(clip.endOffset))
            return (CMTimeMinimum(a, b), CMTimeMaximum(a, b))
        }
    }

    /// The times its graph can show: `shownSpan`, on to the first and last
    /// of `keyframes` where they are outside the clip, with a little room
    /// past them. With `reach` anywhere, also the whole of the timeline, and
    /// as long as the clip before it and after it, to set keyframes in.
    func shownSpan(holding keyframes: [Keyframe<ComponentValue>], reach: KeyframeReach, in timeline: Timeline) -> ClosedRange<Double> {
        var lower = span.lowerBound, upper = span.upperBound
        func include(_ seconds: Double) {
            guard seconds.isFinite else { return }
            lower = min(lower, seconds)
            upper = max(upper, seconds)
        }
        if clip != nil, case .anywhere = reach {
            let length = span.upperBound - span.lowerBound
            include(span.lowerBound - length)
            include(span.upperBound + length)
            include(keyTime(atTimeline: .zero).seconds)
            include(keyTime(atTimeline: timeline.duration).seconds)
        }
        // They are kept in time order.
        for keyframe in [keyframes.first, keyframes.last] { keyframe.map { include($0.time.seconds) } }
        let own = shownSpan
        guard lower < span.lowerBound || upper > span.upperBound else { return own }
        let padded = KeyframeGraphLayout.padded(lower...upper)
        return min(own.lowerBound, padded.lowerBound)...max(own.upperBound, padded.upperBound)
    }
}
