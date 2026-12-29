import CoreGraphics
import CoreMedia
import Foundation

/// A clip's stack and transitions as the compositor sees them: what to
/// draw at each moment, with the times its keyframes and transitions count
/// in. Built when the timeline is, so drawing needs nothing from the
/// project.
struct ClipStack: @unchecked Sendable {
    /// The timeline clip it was made from, so a drawing can take that clip's
    /// new values without being built again (`DrawClip.withValues`). Nil
    /// for a picture drawn as it is, such as a render.
    var clipID: UUID?
    var effects: [Effect] = []
    var anchorPoint = AnimatedValue(Vector2.zero)
    /// Center of the frame of the timeline the clip is in, which is the
    /// center of its fitted picture.
    var center: CGPoint = .zero
    /// Root time minus the time of the timeline the clip is in; inside a
    /// retimed nested timeline, that one's time (`nesting`) minus it.
    var shift: CMTime = .zero
    /// The retimed nested timelines the clip is in.
    var nesting = NestedTime()
    /// The clip's start in its timeline minus its trim start: its source
    /// time is its timeline's time minus this, and its keyframes count in
    /// source time.
    var sourceShift: CMTime = .zero
    /// The clip's transitions, in its timeline's time.
    var edges: EdgeTransitions?
    /// The color space of the timeline the clip is in, which Color steps
    /// convert from and back to.
    var colorSpace = ProjectColorSpace.rec709
    /// The clip, when it is retimed, which says where each moment of its
    /// timeline plays in its source. Otherwise `sourceShift` does.
    var retimed: TimelineClip?
    /// What the clip does with its finished picture across a frame, and how
    /// long a frame of its timeline lasts, which the shutter is part of.
    var shutter = ClipShutter()
    var frameDuration = CMTime.zero
    /// What each Waveform effect of the stack hears, by effect, made when
    /// the timeline is built (`EditingProject.waveformSounds`).
    var sounds: [UUID: WaveformSound] = [:]
    /// Set to draw only some of its steps, as a pattern does.
    @Boxed var partial: PartialStack? = nil
    /// The layout of the pattern the clip is in, for the Joins of its paths.
    @Boxed var lattice: PatternLattice? = nil

    init(
        clip: TimelineClip, center: CGPoint, shift: CMTime, edges: EdgeTransitions? = nil,
        colorSpace: ProjectColorSpace = .rec709, frameDuration: CMTime = .zero
    ) {
        self.init(
            effects: clip.effects, anchorPoint: clip.anchorPoint, center: center, shift: shift,
            sourceShift: CMTimeSubtract(clip.startOffset, clip.trimStart), edges: edges, colorSpace: colorSpace
        )
        clipID = clip.id
        retimed = clip.isRetimed ? clip : nil
        shutter = clip.shutter
        self.frameDuration = frameDuration
    }

    init(
        effects: [Effect] = [], anchorPoint: AnimatedValue<Vector2> = AnimatedValue(.zero), center: CGPoint = .zero,
        shift: CMTime = .zero, sourceShift: CMTime = .zero, edges: EdgeTransitions? = nil,
        colorSpace: ProjectColorSpace = .rec709
    ) {
        self.colorSpace = colorSpace
        self.effects = effects
        self.anchorPoint = anchorPoint
        self.center = center
        self.shift = shift
        self.sourceShift = sourceShift
        self.edges = edges
    }

    /// A stack that does nothing, for a picture drawn as it is.
    static let none = ClipStack()

    /// The clip's time in its own timeline at root time `time`.
    func localTime(atRoot time: CMTime) -> CMTime {
        CMTimeSubtract(nesting.inner(atRoot: time), shift)
    }

    /// The root time `delay` before root time `time`, the delay being in
    /// the time of the clip's timeline.
    func moment(_ delay: CMTime, before time: CMTime) -> CMTime {
        nesting.isEmpty ? CMTimeSubtract(time, delay) : nesting.root(forInner: CMTimeSubtract(nesting.inner(atRoot: time), delay))
    }

    /// What the stack and transitions draw at root time `time`.
    func resolve(atRoot time: CMTime) -> ResolvedClip {
        let local = localTime(atRoot: time)
        var steps = StackFolding.steps(
            effects: joinedEffects(atLocal: local), anchorPoint: anchorPoint, at: sourceTime(atLocal: local), center: center, timelineTime: local
        )
        if let partial {
            steps = Array(steps[partial.steps.clamped(to: steps.indices)])
            if partial.move != .identity { steps.append(.place(matrix: partial.move, opacity: 1)) }
        }
        return ResolvedClip(steps: steps, transition: edges?.effect(at: local))
    }

    /// Whether a Join holds a point of the clip's art.
    var hasJoins: Bool { lattice != nil && effects.contains(where: \.hasJoins) }

    /// The effects with every joined point where its Join puts it at `local`
    /// in the clip's timeline.
    private func joinedEffects(atLocal local: CMTime) -> [Effect] {
        guard let lattice, hasJoins else { return effects }
        return effects.joined(in: lattice.plane(at: local, frameCenter: center), anchorPoint: anchorPoint, at: sourceTime(atLocal: local), center: center)
    }

    /// The transition drawn from two whole pictures playing at root time
    /// `time`, if any (`TransitionRenderer`).
    func transitionFrame(atRoot time: CMTime) -> TransitionFrame? {
        edges?.transitionFrame(at: localTime(atRoot: time))
    }

    /// Whether there is a `transitionFrame` at root time `time`.
    func playsTwoPictures(atRoot time: CMTime) -> Bool {
        edges.map { $0.playsTwoPictures(at: localTime(atRoot: time)) } ?? false
    }

    /// Whether a transition on the clip's own picture plays at root time
    /// `time`.
    func playsOnPicture(atRoot time: CMTime) -> Bool {
        edges.map { $0.playsOnPicture(at: localTime(atRoot: time)) } ?? false
    }

    /// The moment of the clip's source shown at `local` in its timeline,
    /// which its picture, its keyframes and Blend all take
    /// (`TimelineClip.shownSourceTime(atTimelineTime:frame:)`).
    func sourceTime(atLocal local: CMTime) -> CMTime {
        retimed?.shownSourceTime(atTimelineTime: local, frame: frameDuration) ?? CMTimeSubtract(local, sourceShift)
    }

    /// The timeline time a moment of the clip's source is shown at.
    func timelineTime(forSource source: CMTime) -> CMTime {
        retimed?.timelineTime(forShownSourceTime: source, frame: frameDuration) ?? CMTimeAdd(source, sourceShift)
    }

    var hasTransitions: Bool { edges != nil }

    /// Whether an effect in the stack gives a different picture when it is
    /// drawn at another size, such as a blur whose radius is in pixels.
    /// No built-in effect does; an effect package says so with
    /// `dependsOnPixelSize` in its effect.json, as the blurs do.
    var dependsOnPixelSize: Bool {
        effects.contains { $0.enabled && $0.kind.dependsOnPixelSize }
    }

    /// Root-time ranges where the stack or the transitions are changing, in
    /// order and not overlapping. Outside them the clip is drawn the same
    /// way at every moment.
    var animatedRanges: [CMTimeRange] {
        rootRanges(keyframed: effects.flatMap(\.animatedRanges) + [anchorPoint.animatedRange].compactMap { $0 }, lattice: lattice?.cell.animatedRanges, paths: \.animatedRanges)
    }

    /// The same narrowed to where a keyframed value changes, leaving out
    /// where it holds still between keyframes. The clip is drawn the same
    /// way throughout each gap between them, though not necessarily the
    /// same in one gap as in the next. For the render key, which needn't
    /// look at each frame of such a gap.
    var changingRanges: [CMTimeRange] {
        rootRanges(keyframed: effects.flatMap(\.changingRanges) + anchorPoint.changingRanges, lattice: lattice?.cell.changingRanges, paths: \.changingRanges)
    }

    /// `keyframed` (source time) in root time, with where the transitions
    /// play and, for a look that moves by itself, everywhere. `lattice` is
    /// where the pattern's cell changes, in the timeline's time, and its
    /// lines with it. `paths` are the ranges of the paths' effects its Joins
    /// go by.
    private func rootRanges(keyframed: [ClosedRange<CMTime>], lattice ranges: [ClosedRange<CMTime>]?, paths: KeyPath<Effect, [ClosedRange<CMTime>]>) -> [CMTimeRange] {
        let keyframed = keyframed.map {
            // (A backwards clip plays its later footage first.)
            let a = timelineTime(forSource: $0.lowerBound), b = timelineTime(forSource: $0.upperBound)
            return CMTimeRange(
                start: CMTimeAdd(CMTimeMinimum(a, b), shift),
                end: CMTimeAdd(CMTimeMaximum(a, b), shift)
            )
        }
        let transitions = (edges?.animatedRanges ?? []).map {
            CMTimeRange(start: CMTimeAdd($0.start, shift), duration: $0.duration)
        }
        // A look that moves by itself changes at every moment. (Callers
        // only ever ask within where the clip plays.)
        let isHeld = hasJoins
        let others = isHeld ? lattice?.paths ?? [] : []
        let taken = others.flatMap { other in
            (other.effects.flatMap { $0[keyPath: paths] } + [other.anchorPoint.animatedRange].compactMap { $0 }).map { range in
                let a = other.timelineTime(forSource: range.lowerBound), b = other.timelineTime(forSource: range.upperBound)
                return CMTimeMinimum(a, b)...CMTimeMaximum(a, b)
            }
        }
        let lines = isHeld ? ((ranges ?? []) + taken).map { CMTimeRange(start: CMTimeAdd($0.lowerBound, shift), end: CMTimeAdd($0.upperBound, shift)) } : []
        // A cell that follows the art may change with any of it.
        let moving = effects.contains(where: \.changesOnItsOwn) || isHeld && lattice?.followsArt == true
            || others.contains { $0.effects.contains(where: \.changesOnItsOwn) }
            ? [CMTimeRange(start: .zero, duration: CMTime(value: 24 * 3600, timescale: 1))] : []
        return ((keyframed + transitions + lines).map(inRoot) + moving).merged()
    }

    /// `range`, with `shift` added, in root time: inside a retimed nested
    /// timeline, a hair wider for rounding.
    private func inRoot(_ range: CMTimeRange) -> CMTimeRange {
        guard !nesting.isEmpty else { return range }
        let hair = CMTime(value: 5, timescale: 240_000)
        let a = nesting.root(forInner: range.start), b = nesting.root(forInner: range.end)
        return CMTimeRange(start: CMTimeSubtract(CMTimeMinimum(a, b), hair), end: CMTimeAdd(CMTimeMaximum(a, b), hair))
    }

    /// Whether the stack changes the picture at any moment of `range`.
    func isNoOp(over range: CMTimeRange, frame: CMTime) -> Bool {
        if !resolve(atRoot: range.start).steps.isEmpty { return false }
        return !animatedRanges.contains { animated in
            let overlap = animated.intersection(range)
            return overlap.isValid && overlap.duration > .zero
        }
    }
}

extension Array where Element == CMTimeRange {
    /// Sorted, with ranges that touch or overlap joined.
    func merged() -> [CMTimeRange] {
        var merged: [CMTimeRange] = []
        for range in sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, range.start <= last.end {
                merged[merged.count - 1] = CMTimeRange(start: last.start, end: CMTimeMaximum(last.end, range.end))
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

/// A clip's stack and transitions at one moment, ready to draw.
struct ResolvedClip: Equatable {
    var steps: [ResolvedStep]
    /// What the clip's transitions do now; nil when it has none.
    var transition: EdgeTransitions.Effect?

    /// The product of the stack's placing steps, skipping the others: all a
    /// pass-through nested clip can apply.
    var placement: (matrix: CGAffineTransform, opacity: Double) {
        var matrix = CGAffineTransform.identity
        var opacity = 1.0
        for case .place(let m, let o) in steps {
            matrix = matrix.concatenating(m)
            opacity *= o
        }
        return (matrix, opacity)
    }

    /// Whether any step works on the picture's pixels, which costs more than
    /// moving it: blending and grading.
    var changesPixels: Bool {
        steps.contains {
            switch $0 {
            case .blend, .color, .matte, .pathMask, .subjectMask, .combinedMask, .shape, .outlineStroke, .look, .waveform: true
            case .place, .mark: false
            }
        }
    }
}
