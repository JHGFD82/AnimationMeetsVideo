import CoreMedia
import os
import Foundation

// Time and Shutter (see docs/effects.md, "Time and Shutter"): what a clip
// does to time, above its stack, and what it does with the finished picture,
// below its transitions. Neither is an effect in the stack.

/// How a retimed clip gets frames between the source's own.
enum FrameBlending: String, CaseIterable, Identifiable, Sendable {
    /// The nearest frame is shown.
    case off
    /// The two nearest frames are mixed.
    case blend
    /// In-between frames built from optical flow. Too slow to draw live, so
    /// the viewer shows it as Blend until a stretch is rendered.
    case opticalFlow

    var id: Self { self }

    var name: String {
        switch self {
        case .off: "Off"
        case .blend: "Blend"
        case .opticalFlow: "Optical Flow"
        }
    }
}

/// What a retimed clip's sound does while its speed isn't 100%.
enum SoundMode: String, CaseIterable, Identifiable, Sendable {
    /// Plays at the new speed at its own pitch.
    case keepPitch
    /// Speeds up and slows down like tape, pitch and all.
    case changePitch
    /// Silent.
    case mute

    var id: Self { self }

    var name: String {
        switch self {
        case .keepPitch: "Keep Pitch"
        case .changePitch: "Change Pitch"
        case .mute: "Mute"
        }
    }
}

/// Earlier source frames layered under the current one.
struct Echo: Equatable, Sendable {
    static let countRange = 1...16
    static let decayRange = 0.0...1.0

    var count = 4
    /// The timeline time between one copy and the next.
    var delay: CMTime
    /// How strong each copy is next to the one in front of it.
    var decay = 0.6

    var clamped: Echo {
        Echo(
            count: count.clamped(between: Self.countRange.lowerBound, and: Self.countRange.upperBound),
            delay: CMTimeMaximum(delay, CMTime(value: 1, timescale: 1000)),
            decay: decay.clamped(between: Self.decayRange.lowerBound, and: Self.decayRange.upperBound)
        )
    }
}

/// What a clip does to time, above its stack: which source frames the rest
/// of the clip receives.
struct ClipTime: Equatable, Sendable {
    /// A percentage, 100 playing at the source's own speed and negative
    /// playing it backwards. Keyframed in the clip's source time (see
    /// `TimelineClip.timelineTime(forSourceTime:)`). The first keyframe's
    /// sign (or the value's, with none) is the clip's direction; a speed
    /// can't turn around partway (that would take forever to play), so the
    /// other keyframes keep that direction, and no speed is under 1%.
    var speed = AnimatedValue(100.0)
    var frameBlending = FrameBlending.off
    var echo: Echo?
    var sound = SoundMode.keepPitch
    /// The motion designer's points the speed was written from, while it
    /// still is that speed (`MotionDesign`).
    var design: MotionDesign?

    /// How fast a clip may play, in either direction.
    static let speedRange = 1.0...10_000.0

    /// The speeds, as percentages, retimed sound is heard at: AVFoundation's
    /// time-pitch algorithms are documented for 1/32 to 32 times. Outside,
    /// a reader handed back no sound for the piece, and an export of a
    /// timeline whose only sound was a clip at 2% wrote an empty WAV and
    /// called it done (F109); so sound outside is left out, silent alike
    /// in playback and export. A ramp through a near-stop goes quiet over
    /// it and plays on either side.
    static let soundSpeeds = 3.125...3200.0

    /// Whether `file` of sound played over `length` of the timeline is
    /// within `soundSpeeds`, give or take rounding.
    static func playsSound(file: CMTime, over length: CMTime) -> Bool {
        guard length > .zero, file > .zero else { return false }
        let speed = 100 * file.seconds / length.seconds
        return speed >= soundSpeeds.lowerBound * 0.999 && speed <= soundSpeeds.upperBound * 1.001
    }

    /// `speed` held to `speedRange` in size, keeping its sign (zero counts
    /// as forwards).
    static func clampedSpeed(_ speed: Double) -> Double {
        let size = abs(speed).clamped(between: speedRange.lowerBound, and: speedRange.upperBound)
        return speed < 0 ? -size : size
    }

    /// Whether the speed plays the source backwards.
    var isReversed: Bool { Self.isReversed(speed) }

    /// Whether `speed` plays backwards: its first keyframe's sign, or its
    /// value's with none.
    static func isReversed(_ speed: AnimatedValue<Double>) -> Bool {
        (speed.keyframes.first?.value ?? speed.value) < 0
    }

    /// How fast a speed `value` plays in a clip going the way `reversed`
    /// says, as a size. A value eased past zero, or under 1% that way, is
    /// held at 1%: the clip can't turn around, and taking the value's size
    /// instead would play a dip to -50% as 50% forwards.
    static func playedSize(_ value: Double, reversed: Bool) -> Double {
        let along = reversed ? -value : value
        return along.clamped(between: speedRange.lowerBound, and: speedRange.upperBound)
    }

    /// The speed turned to play forwards or backwards, with its sizes,
    /// keyframes and eases as they were: 100% becomes -100%.
    mutating func setReversed(_ reversed: Bool) {
        let sign: Double = reversed ? -1 : 1
        speed = AnimatedValue(
            abs(speed.value) * sign,
            keyframes: speed.keyframes.map { $0.with(value: abs($0.value) * sign) }
        )
    }

    var isDefault: Bool { self == ClipTime() }
}

/// Motion blur: the finished clip drawn at several moments across the
/// shutter and averaged.
struct MotionBlur: Equatable, Sendable {
    static let angleRange = 0.0...360.0
    static let sampleRange = 2...64

    /// How much of a frame the shutter is open, in degrees (180 is half).
    var angle = 180.0
    var samples = 8

    var clamped: MotionBlur {
        MotionBlur(
            angle: angle.clamped(between: Self.angleRange.lowerBound, and: Self.angleRange.upperBound),
            samples: samples.clamped(between: Self.sampleRange.lowerBound, and: Self.sampleRange.upperBound)
        )
    }
}

/// Copies of the finished clip from earlier moments, movement and all.
struct Trails: Equatable, Sendable {
    var count = 4
    var delay: CMTime
    var decay = 0.6

    var clamped: Trails {
        let echo = Echo(count: count, delay: delay, decay: decay).clamped
        return Trails(count: echo.count, delay: echo.delay, decay: echo.decay)
    }
}

/// What a clip does with its finished picture, below its transitions.
struct ClipShutter: Equatable, Sendable {
    var motionBlur: MotionBlur?
    var trails: Trails?

    var isOff: Bool { motionBlur == nil && trails == nil }
}

// MARK: - Timing

extension TimelineClip {
    /// Whether the clip plays at anything but its source's own speed.
    var isRetimed: Bool { time.speed != AnimatedValue(100.0) }

    /// Whether the clip plays its source backwards: its leading edge on the
    /// timeline is the end of its trim.
    var isReversed: Bool { time.isReversed }

    /// How fast the clip plays at a moment of its source, as a percentage,
    /// negative when it plays backwards.
    ///
    /// Speed keyframes are part of how the footage plays, so a looped clip
    /// repeats them in every iteration: they are kept, and read, in the
    /// part of the source it repeats, where its other keyframes run on.
    func speed(atSource sourceTime: CMTime) -> Double {
        let reversed = isReversed
        let size = ClipTime.playedSize(time.speed.value(at: speedTime(sourceTime)), reversed: reversed)
        return reversed ? -size : size
    }

    /// The timeline time the source takes to play from `a` to `b` (negative
    /// when `b` is before `a`): the length of a clip's source range at its
    /// speed. Speed is a rate, so a clip at 50% takes twice as long.
    func timelineLength(ofSource a: CMTime, to b: CMTime) -> CMTime {
        if b < a { return CMTimeMultiply(timelineLength(ofSource: b, to: a), multiplier: -1) }
        let span = CMTimeSubtract(b, a)
        guard !time.speed.isAnimated else {
            let integral = SpeedIntegral.of(time.speed)
            if let ramp = LoopedRamp(self, integral) { return Self.nearestTick(ramp.at(b) - ramp.at(a)) }
            return Self.nearestTick(integral.length(from: a.seconds, to: b.seconds))
        }
        let speed = abs(speed(atSource: a))
        if speed == 100 { return span }
        return Self.onGrid(Self.scaled(span, byPercent: speed, dividing: true))
    }

    /// `time` on the 1/240000 s grid a ramp's times are kept to, when it
    /// is within a tenth of a tick (0.4 µs) of it. Every common frame
    /// rate's frames are on that grid, so a length meant to be whole frames
    /// comes out exactly that. Worked out from trims in nanoseconds, or at
    /// a speed that is no small ratio, it came out a hair off instead, and
    /// an end a hair past its frame sent the next clip to the frame after:
    /// a gap of one frame that couldn't be closed (code-review-notes.md,
    /// F164). A time further off is kept as it is: a frame at 7 fps is
    /// between ticks.
    private static func onGrid(_ time: CMTime) -> CMTime {
        let tick = CMTimeConvertScale(time, timescale: 240_000, method: .roundHalfAwayFromZero)
        let off = CMTimeAbsoluteValue(CMTimeSubtract(time, tick))
        return off <= CMTime(value: 1, timescale: 2_400_000) ? tick : time
    }

    /// A moment of the source free of CoreMedia's rounding to nanoseconds:
    /// on the grid when it is near it (`onGrid`), else in thousandths of a
    /// tick. A time in nanoseconds can't be added to one in 1/24000 s
    /// exactly, the sum needing a timescale past Int32, so every trim and
    /// cut made from it was rounded again. Others are left alone.
    static func withoutNanoseconds(_ time: CMTime) -> CMTime {
        guard time.isNumeric, time.timescale == 1_000_000_000 else { return time }
        let near = onGrid(time)
        guard near.timescale == 1_000_000_000 else { return near }
        return CMTimeConvertScale(time, timescale: finest, method: .roundHalfAwayFromZero)
    }

    /// A thousandth of a tick of the 1/240000 s grid: adds exactly to
    /// anything on the grid, at a timescale that fits.
    private static let finest: CMTimeScale = 240_000_000

    /// The clip with its trim free of nanoseconds (`withoutNanoseconds`).
    var withoutNanosecondTrims: TimelineClip {
        var clip = self
        clip.trimStart = Self.withoutNanoseconds(trimStart)
        clip.trimEnd = Self.withoutNanoseconds(trimEnd)
        return clip
    }

    /// `time` times `percent / 100`, or divided by it when `dividing`. A
    /// percentage that is a fraction of denominator at most 10 000 is a
    /// ratio of integers (37.5 is 75/2, 33.333… is 100/3; `fraction(of:)`),
    /// and CoreMedia multiplies by a ratio exactly, raising
    /// the timescale as it needs; by a Double it rounds to the nanosecond.
    /// 1.75 s at 37.5% came out 4666666667 ns, 0.3 ns past its 112th
    /// frame, and an export of it wrote a 113th (code-review-notes.md,
    /// F140). Other percentages still go by the Double.
    static func scaled(_ time: CMTime, byPercent percent: Double, dividing: Bool = false) -> CMTime {
        if let (numerator, denominator) = fraction(of: percent), numerator != 0 {
            var multiplier = dividing ? 100 * denominator : numerator
            var divisor = dividing ? numerator : 100 * denominator
            if divisor < 0 { multiplier = -multiplier; divisor = -divisor }
            let common = greatestCommonDivisor(abs(multiplier), divisor)
            multiplier /= common
            divisor /= common
            if abs(multiplier) <= Int64(Int32.max), divisor <= Int64(Int32.max) {
                return CMTimeMultiplyByRatio(time, multiplier: Int32(multiplier), divisor: Int32(divisor))
            }
        }
        return CMTimeMultiplyByFloat64(time, multiplier: dividing ? 100 / percent : percent / 100)
    }

    /// `value` as `numerator / denominator` in lowest terms, the
    /// denominator at most 10 000, when such a fraction is within a
    /// billionth of it: 37.5 is 75/2, and 33.333… (a third of the way to
    /// 100, as a Double) 100/3. Nil when none is. Found by continued
    /// fractions, whose convergents are the closest fractions for their
    /// denominators.
    static func fraction(of value: Double) -> (Int64, Int64)? {
        guard value.isFinite, abs(value) < 1e9 else { return nil }
        let sign: Int64 = value < 0 ? -1 : 1
        let target = abs(value)
        // Convergents h/k of the continued fraction of `target`.
        var (h0, h1): (Int64, Int64) = (0, 1)
        var (k0, k1): (Int64, Int64) = (1, 0)
        var rest = target
        for _ in 0..<40 {
            let whole = rest.rounded(.down)
            guard whole < 1e12 else { return nil }
            let a = Int64(whole)
            (h0, h1) = (h1, a * h1 + h0)
            (k0, k1) = (k1, a * k1 + k0)
            guard k1 <= 10_000 else { return nil }
            if abs(Double(h1) / Double(k1) - target) <= 1e-9 * max(1, target) {
                let common = greatestCommonDivisor(h1, k1)
                return (sign * h1 / common, k1 / common)
            }
            let fractional = rest - whole
            guard fractional > 1e-15 else { return nil }
            rest = 1 / fractional
        }
        return nil
    }

    private static func greatestCommonDivisor(_ a: Int64, _ b: Int64) -> Int64 {
        var (a, b) = (a, b)
        while b != 0 { (a, b) = (b, a % b) }
        return max(a, 1)
    }

    /// How long the clip lasts on the timeline.
    var placedDuration: CMTime {
        timelineLength(ofSource: trimStart, to: trimEnd)
    }

    /// The timeline time the source's `sourceTime` plays at.
    func timelineTime(forSourceTime sourceTime: CMTime) -> CMTime {
        // Backwards, the clip starts at the end of its trim.
        CMTimeAdd(startOffset, isReversed ? timelineLength(ofSource: sourceTime, to: trimEnd) : timelineLength(ofSource: trimStart, to: sourceTime))
    }

    /// The moment of the source playing at `time` in the timeline.
    func sourceTime(atTimelineTime time: CMTime) -> CMTime {
        let elapsed = CMTimeSubtract(time, startOffset)
        let reversed = isReversed
        // Backwards, the source is run from the end of the trim toward its
        // start.
        let anchor = reversed ? trimEnd : trimStart
        guard self.time.speed.isAnimated else {
            let speed = abs(speed(atSource: trimStart))
            let moved = speed == 100 ? elapsed : Self.scaled(elapsed, byPercent: speed)
            return Self.withoutNanoseconds(reversed ? CMTimeSubtract(anchor, moved) : CMTimeAdd(anchor, moved))
        }
        // Playing the source takes more time the more of it has played, so
        // find where the time that has passed is used up.
        // No time passed is the anchor itself, not the integral's round trip.
        guard elapsed != .zero else { return anchor }
        let integral = SpeedIntegral.of(self.time.speed)
        let passed = reversed ? -elapsed.seconds : elapsed.seconds
        if let ramp = LoopedRamp(self, integral) { return ramp.source(at: ramp.at(anchor) + passed) }
        return Self.nearestTick(integral.source(atIntegral: integral.at(anchor.seconds) + passed))
    }

    /// `seconds` on the 1/240000 s grid a ramp's times are placed on, to
    /// the nearest tick. `CMTime(seconds:)` cuts down instead, and 13/24 s
    /// is 129999.99… ticks in a Double, so a ramp's first frame came out a
    /// tick before its trim: on a scene cut, the previous scene's frame.
    static func nearestTick(_ seconds: Double) -> CMTime {
        guard seconds.isFinite, abs(seconds) < 1e12 else { return CMTime(seconds: seconds, preferredTimescale: 240_000) }
        return CMTime(value: Int64((seconds * 240_000).rounded()), timescale: 240_000)
    }

    /// `seconds` on that grid when it is meant to be (`onGrid`), else in
    /// thousandths of a tick. At 30% a tick of source is three of the
    /// timeline, so a looped clip begun on one had every loop point off its
    /// frame.
    static func finely(_ seconds: Double) -> CMTime {
        guard seconds.isFinite, abs(seconds) < 1e9 else { return nearestTick(seconds) }
        return onGrid(CMTime(value: Int64((seconds * Double(finest)).rounded()), timescale: finest))
    }

    /// The moment of the source shown at timeline `time`, `frame` being the
    /// timeline's frame: what the picture is, and what source-relative
    /// keyframes, expressions and Blend are read at. One mapping for all of
    /// them, where reading them at `sourceTime(atTimelineTime:)` read a
    /// backwards clip a frame off its picture (F106).
    ///
    /// A clip's source range is end-exclusive, `[trimStart, trimEnd)`.
    /// Forwards, the frame at `time` shows the source from
    /// `sourceTime(atTimelineTime: time)` on, so the two are one. Backwards,
    /// a timeline frame `[time, time + frame)` plays the source span below
    /// `sourceTime(atTimelineTime: time)` down to
    /// `sourceTime(atTimelineTime: time + frame)`, and its picture is the
    /// frame that span starts at in the file: the lower end. So a backwards
    /// clip begins on its last included frame, `trimEnd` less a frame's
    /// worth, not at the exclusive out point, and ends exactly on
    /// `trimStart`. At 50% it shows each frame twice, last first, as
    /// forwards does first first. `sourceTime(atTimelineTime:)` stays the
    /// clip's edges' mapping, for trims and splits.
    func shownSourceTime(atTimelineTime time: CMTime, frame: CMTime) -> CMTime {
        isReversed ? sourceTime(atTimelineTime: CMTimeAdd(time, frame)) : sourceTime(atTimelineTime: time)
    }

    /// The timeline time at which `shownSourceTime(atTimelineTime:frame:)`
    /// is `source`: where a keyframe set on that moment of the source is.
    func timelineTime(forShownSourceTime source: CMTime, frame: CMTime) -> CMTime {
        isReversed ? CMTimeSubtract(timelineTime(forSourceTime: source), frame) : timelineTime(forSourceTime: source)
    }

    /// How much source plays in `length` of timeline time from the clip's
    /// start (what trimming the end to that length leaves).
    func sourceDuration(forPlaced length: CMTime) -> CMTime {
        let end = sourceTime(atTimelineTime: CMTimeAdd(startOffset, length))
        return isReversed ? CMTimeSubtract(trimEnd, end) : CMTimeSubtract(end, trimStart)
    }

    /// The clip trimmed at its trailing edge to last `length` on the
    /// timeline: the end of the trim, or the start of it when backwards.
    func lasting(_ length: CMTime) -> TimelineClip {
        var clip = self
        let source = sourceDuration(forPlaced: length)
        if isReversed { clip.trimStart = CMTimeSubtract(trimEnd, source) } else { clip.trimEnd = CMTimeAdd(trimStart, source) }
        return clip.settled(lasting: length)
    }

    /// Moves the clip's trailing edge to timeline `time`, its source
    /// running on (or stopping short) at its speed there: the end of the
    /// trim, or the start of it when backwards. Nothing else moves.
    mutating func setTrailingEdge(at time: CMTime) {
        let source = sourceTime(atTimelineTime: time)
        if isReversed { trimStart = source } else { trimEnd = source }
        self = settled(lasting: CMTimeSubtract(time, startOffset))
    }

    /// Moves the clip's leading edge to timeline `time`, keeping every
    /// other frame where it is: the start of the trim (the end of it when
    /// backwards) moves by as much source as plays between the two at the
    /// clip's speed.
    mutating func setLeadingEdge(at time: CMTime) {
        let source = sourceTime(atTimelineTime: time)
        let end = endOffset
        if isReversed { trimEnd = source } else { trimStart = source }
        startOffset = time
        self = settled(lasting: CMTimeSubtract(end, time))
    }

    /// The clip, which lasts `length` but for rounding, lasting exactly
    /// that. A ramp's source times and lengths are both on the 1/240000 s
    /// grid, and at 30% a tick of source is three of the timeline, so most
    /// lengths were out of reach; the trim's end is nudged by the part of a
    /// tick left over. The end, whichever edge moved and whichever way the
    /// clip plays: it is exclusive, so a hair more or less of it shows no
    /// other frame, where a trim starting a hair early shows the frame
    /// before. Left as it is when the length is further off than rounding
    /// explains, or can't be reached.
    func settled(lasting length: CMTime) -> TimelineClip {
        var tried = withoutNanosecondTrims
        for _ in 0..<12 {
            let missing = CMTimeSubtract(length, tried.placedDuration)
            if missing == .zero { return tried }
            guard CMTimeAbsoluteValue(missing) < Timeline.abutmentTolerance else { return self }
            // Short of the middle of the tick aimed for, so a length that
            // was nearly rounded the other way doesn't go past it.
            let seconds = abs(missing.seconds)
            let towards = tried.isRetimed ? max(seconds - 0.4 / 240_000, seconds * 0.6) : seconds
            // Taken off a looped clip, it is off the iteration before a
            // loop point, which ends at another speed than one begins at.
            let end = loop != nil && missing < .zero ? CMTimeSubtract(tried.trimEnd, SourceFold.tolerance) : tried.trimEnd
            let source = towards * abs(tried.speed(atSource: end)) / 100
            let nudge = CMTime(value: Int64((source * Double(Self.finest)).rounded(.up)), timescale: Self.finest)
            tried.trimEnd = missing > .zero ? CMTimeAdd(tried.trimEnd, nudge) : CMTimeSubtract(tried.trimEnd, nudge)
            guard tried.trimEnd > tried.trimStart else { return self }
        }
        return self
    }

    /// The footage beyond the clip's ends in a source `sourceLength` long,
    /// as lengths of timeline time at the clip's speed there: before its
    /// first frame on the timeline (`head`) and after its last (`tail`).
    /// Backwards, the footage before its start is after its trim in the
    /// file, and the footage after its end before it. Only the part of the
    /// source in `footage` counts, when given (its scenes).
    func spareFootage(sourceLength: CMTime, within footage: CMTimeRange? = nil) -> (head: CMTime, tail: CMTime) {
        let first = CMTimeMaximum(.zero, footage?.start ?? .zero)
        // A millisecond over, so a retimed clip's rounded times don't lose
        // the last whole frame: it still starts well before the cut.
        let last = footage.map { CMTimeMinimum(sourceLength, CMTimeAdd($0.end, CMTime(value: 1, timescale: 1000))) } ?? sourceLength
        let before = first < trimStart ? CMTimeMaximum(.zero, timelineLength(ofSource: first, to: trimStart)) : .zero
        let after = trimEnd < last ? CMTimeMaximum(.zero, timelineLength(ofSource: trimEnd, to: last)) : .zero
        return isReversed ? (after, before) : (before, after)
    }

    /// How much source plays in `length` of timeline time just before the
    /// clip's start (`beforeStart`) or just after its end, at its speed
    /// there.
    func sourceSpan(_ length: CMTime, beforeStart: Bool) -> CMTime {
        guard isRetimed else { return length }
        let edge = beforeStart ? startOffset : endOffset
        let beyond = beforeStart ? CMTimeSubtract(edge, length) : CMTimeAdd(edge, length)
        return CMTimeAbsoluteValue(CMTimeSubtract(sourceTime(atTimelineTime: beyond), sourceTime(atTimelineTime: edge)))
    }

    /// How far a drag of the footage by `placedDelta` of timeline time moves
    /// it in the source, at the speed the clip starts at.
    func sourceDelta(forPlacedDelta placedDelta: CMTime) -> CMTime {
        let speed = speed(atSource: trimStart)
        if speed == 100 { return placedDelta }
        return Self.scaled(placedDelta, byPercent: speed)
    }
}

/// The time the source takes to play, as a function of how far into it:
/// the integral of `100 / speed` over source seconds, measured from the
/// speed's first keyframe. Outside the keyframes the speed is constant, so
/// the integral is a line.
///
/// Between keyframes it is built once, by adaptive Gauss-Kronrod (a 15-point
/// rule, with the 7-point Gauss rule inside it as its error estimate): a
/// piece is split until each cell's estimate is within its share of
/// `pieceTolerance`. The edges of the cells and the integral up to each are
/// kept, so a query finds its cell by binary search and integrates only the
/// part of that cell before it, and the inverse (`source(atIntegral:)`)
/// brackets the cell by the totals and solves inside it.
///
/// Accuracy budget, in seconds of timeline time:
///  - the curve is read at exact `Double` times (`value(atSeconds:)`), so
///    no time is cut to a grid;
///  - a piece's cells add up to within `pieceTolerance` (1e-8) of the true
///    integral, as far as the error estimate is true, and the part of a
///    cell a query adds is within another `pieceTolerance`. So `at(s)` is
///    within `(pieces before s + 2) * pieceTolerance` (one less at a
///    keyframe), plus about 1e-13 of the value for rounding;
///  - the inverse lands within `timeTolerance` (1e-9) of the target on
///    `at`'s own curve, so the round trip adds that, scaled by the speed.
/// All of it is small against the 1/240000 s the result is rounded to
/// (4e-6), which is the limit on a placed time.
struct SpeedIntegral {
    private let speed: AnimatedValue<Double>
    /// Cell edges, ascending: every keyframe time, and between them the
    /// points where a piece was split.
    private let edges: [Double]
    /// The integral at each edge.
    private let totals: [Double]

    /// What a piece's cells may be off by in total, and a query's partial
    /// cell too.
    static let pieceTolerance = 1e-8
    /// How far the inverse may land from the target, in timeline seconds.
    static let timeTolerance = 1e-9

    /// A cell is split to at most this many halvings.
    private static let maxDepth = 48

    /// The few most recently used, since a speed is asked about over and
    /// over (every clip block, frame and render key) between edits.
    private static let recent = OSAllocatedUnfairLock(initialState: [SpeedIntegral]())

    /// The integral of `speed`, from the cache if it was made lately.
    static func of(_ speed: AnimatedValue<Double>) -> SpeedIntegral {
        if let found = recent.withLock({ $0.first { $0.speed == speed } }) { return found }
        let made = SpeedIntegral(speed)
        recent.withLock { cache in
            cache.append(made)
            if cache.count > 8 { cache.removeFirst() }
        }
        return made
    }

    /// Builds the cells; use `of` unless the cache is in the way.
    init(_ speed: AnimatedValue<Double>) {
        self.speed = speed
        let times = speed.keyframes.map(\.time.seconds)
        guard let first = times.first else {
            edges = []
            totals = []
            return
        }
        var edges = [first], totals = [0.0]
        for (a, b) in zip(times, times.dropFirst()) where b > a {
            var cells = [(end: Double, value: Double)]()
            Self.split(speed, a, b, tolerance: Self.pieceTolerance, depth: 0, into: &cells)
            for cell in cells {
                edges.append(cell.end)
                totals.append(totals[totals.count - 1] + cell.value)
            }
        }
        self.edges = edges
        self.totals = totals
    }

    /// The cell edges, for tests.
    var cellEdges: [Double] { edges }

    private static func rate(_ speed: AnimatedValue<Double>, at seconds: Double) -> Double {
        // Sizes only, along the clip's direction (see `playedSize`).
        return 100 / ClipTime.playedSize(speed.value(atSeconds: seconds), reversed: ClipTime.isReversed(speed))
    }

    private static let kronrodNodes = [0.991455371120813, 0.949107912342759, 0.864864423359769, 0.741531185599394, 0.586087235467691, 0.405845151377397, 0.207784955007898, 0.0]
    private static let kronrodWeights = [0.022935322010529, 0.063092092629979, 0.104790010322250, 0.140653259715525, 0.169004726639267, 0.190350578064785, 0.204432940075298, 0.209482141084728]
    private static let gaussWeights = [0.129484966168870, 0.279705391489277, 0.381830050505119, 0.417959183673469]

    /// The 15-point Kronrod estimate of the integral over `a...b` and the
    /// distance to the 7-point Gauss one, which says how far to trust it.
    private static func kronrod(_ speed: AnimatedValue<Double>, _ a: Double, _ b: Double) -> (value: Double, error: Double) {
        let centre = (a + b) / 2, half = (b - a) / 2
        var kronrodSum = 0.0, gaussSum = 0.0
        for index in 0..<8 {
            let node = kronrodNodes[index]
            let sum = index == 7
                ? rate(speed, at: centre)
                : rate(speed, at: centre - half * node) + rate(speed, at: centre + half * node)
            kronrodSum += kronrodWeights[index] * sum
            if index % 2 == 1 { gaussSum += gaussWeights[index / 2] * sum }
        }
        return (kronrodSum * half, abs(kronrodSum - gaussSum) * half)
    }

    /// Whether an estimate is within `tolerance`, or as close as rounding lets
    /// it get (so a tolerance halved many times can't ask for the impossible).
    private static func settled(_ estimate: (value: Double, error: Double), tolerance: Double, depth: Int) -> Bool {
        estimate.error <= max(tolerance, 64 * Double.ulpOfOne * abs(estimate.value)) || depth >= maxDepth
    }

    /// Splits `a...b` until each cell is settled, appending each with the
    /// integral over it. A cell's share of the tolerance is halved with each
    /// split, so the shares add up to the tolerance.
    private static func split(_ speed: AnimatedValue<Double>, _ a: Double, _ b: Double, tolerance: Double, depth: Int, into cells: inout [(end: Double, value: Double)]) {
        let estimate = kronrod(speed, a, b)
        if settled(estimate, tolerance: tolerance, depth: depth) {
            cells.append((b, estimate.value))
            return
        }
        let middle = (a + b) / 2
        split(speed, a, middle, tolerance: tolerance / 2, depth: depth + 1, into: &cells)
        split(speed, middle, b, tolerance: tolerance / 2, depth: depth + 1, into: &cells)
    }

    /// The integral over `a...b`, split as far as it needs to be.
    private static func integrate(_ speed: AnimatedValue<Double>, _ a: Double, _ b: Double, tolerance: Double, depth: Int = 0) -> Double {
        guard b > a else { return 0 }
        let estimate = kronrod(speed, a, b)
        if settled(estimate, tolerance: tolerance, depth: depth) { return estimate.value }
        let middle = (a + b) / 2
        return integrate(speed, a, middle, tolerance: tolerance / 2, depth: depth + 1)
            + integrate(speed, middle, b, tolerance: tolerance / 2, depth: depth + 1)
    }

    /// The cell `seconds` is in: the last edge at or before it.
    private func cell(containing seconds: Double) -> Int {
        var low = 0, high = edges.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if edges[middle] <= seconds { low = middle } else { high = middle }
        }
        return low
    }

    /// The integral at `seconds` of source time.
    func at(_ seconds: Double) -> Double {
        guard let first = edges.first, let last = edges.last else { return seconds * Self.rate(speed, at: 0) }
        if seconds <= first { return (seconds - first) * Self.rate(speed, at: first) }
        if seconds >= last { return totals[totals.count - 1] + (seconds - last) * Self.rate(speed, at: last) }
        let index = cell(containing: seconds)
        return totals[index] + Self.integrate(speed, edges[index], seconds, tolerance: Self.pieceTolerance)
    }

    /// The source time, in seconds, whose integral is `target`: the inverse
    /// of `at`. The rate is always positive, so `at` only rises and the
    /// answer is the only one. The totals say which cell it is in; there it
    /// is found by Newton's method, whose step is the timeline time left over
    /// divided by the rate. A step that leaves the bracket the cell and
    /// earlier steps have narrowed, or that fails to halve the error, is
    /// replaced by bisection, so it always ends.
    func source(atIntegral target: Double) -> Double {
        guard let first = edges.first, let last = edges.last else { return target / Self.rate(speed, at: 0) }
        if target <= 0 { return first + target / Self.rate(speed, at: first) }
        let end = totals[totals.count - 1]
        if target >= end { return last + (target - end) / Self.rate(speed, at: last) }
        // The last edge whose total is at or below the target.
        var low = 0, high = totals.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if totals[middle] <= target { low = middle } else { high = middle }
        }
        if totals[low] == target { return edges[low] }
        let remaining = target - totals[low]
        var lower = edges[low], upper = edges[low + 1]
        var guess = lower + (upper - lower) * remaining / (totals[low + 1] - totals[low])
        var lastError = Double.infinity
        for _ in 0..<100 {
            let error = Self.integrate(speed, edges[low], guess, tolerance: Self.pieceTolerance) - remaining
            if abs(error) <= Self.timeTolerance || upper - lower <= 1e-12 { break }
            if error < 0 { lower = guess } else { upper = guess }
            var next = guess - error / Self.rate(speed, at: guess)
            if !(next > lower && next < upper) || abs(error) > lastError / 2 { next = (lower + upper) / 2 }
            lastError = abs(error)
            guess = next
        }
        return guess
    }

    /// The time in seconds the source takes to play from `a` to `b`.
    func length(from a: Double, to b: Double) -> Double {
        at(b) - at(a)
    }
}

// MARK: - Editing

extension EditingProject {
    /// Applies `change` to a clip's time settings. Retiming changes how long
    /// the clip lasts, so its end is put back on a frame and the clips after
    /// it on its layer move by as much as its end did, as when it is trimmed.
    /// One that gets too long for the room before a clip tied to the music,
    /// which holds still, plays less of its footage: its end is trimmed
    /// there (`rippleRoom`).
    mutating func editTime(
        ofClip clipID: UUID,
        in timelineID: UUID,
        layer layerID: UUID,
        _ change: (inout ClipTime) -> Void
    ) {
        guard let timeline = timeline(id: timelineID),
              var clip = timeline.layer(id: layerID)?.clips.first(id: clipID)
        else {
            return
        }
        var settings = clip.time
        change(&settings)
        // Every keyframe goes the way the first does.
        let direction: Double = settings.isReversed ? -1 : 1
        settings.speed = AnimatedValue(
            Self.clampedSpeed(settings.speed.value, direction: direction),
            keyframes: settings.speed.keyframes.map {
                $0.with(value: Self.clampedSpeed($0.value, direction: direction))
            }
        )
        settings.echo = settings.echo?.clamped
        guard settings != clip.time else { return }
        let old = clip
        if clip.loop != nil {
            clip = loopedClip(clip, taking: settings, in: timeline)
            // Put back where it was on the timeline below, from there.
            if let placement = clip.effects.firstIndex(where: { $0.kind == .patternClip }),
               let was = old.effects.first(where: { $0.id == clip.effects[placement].id }) {
                clip.effects[placement] = was
            }
        } else {
            clip.time = settings
            clip = coveringWholeFrames(clip, in: timeline)
        }
        if let room = rippleRoom(after: old, among: timeline.layer(id: layerID)?.clips ?? [], in: timeline)?.room {
            let locked = isFrameLocked(clip)
            let end = CMTimeAdd(timeline.placementTime(old.endOffset, .nearest, frameLocked: locked), room)
            if CMTimeSubtract(clip.endOffset, end) > SourceFold.tolerance {
                clip.setTrailingEdge(at: timeline.placementTime(end, .down, frameLocked: locked))
            }
        }
        clip.keepPatternPlacement(where: old, frame: timeline.frameDuration)
        applyRipple(clip, in: timelineID, layer: layerID)
    }

    private static func clampedSpeed(_ speed: Double, direction: Double) -> Double {
        abs(ClipTime.clampedSpeed(speed)) * direction
    }
}
