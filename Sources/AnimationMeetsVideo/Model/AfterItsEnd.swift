import CoreMedia
import Foundation

/// What a clip plays once its source has ended, for a source that can be
/// asked for more: an animated picture's frames go round, stay on the last,
/// or stop (see docs/pattern-designer.md, "On the timeline").
enum AfterItsEnd: String, CaseIterable, Identifiable, Sendable {
    case loop, hold, stop

    var id: String { rawValue }

    var name: String {
        switch self {
        case .loop: "Loop"
        case .hold: "Hold"
        case .stop: "Stop"
        }
    }
}

/// Where in a source that runs on each moment of its clip is. The clip's
/// own source time has no end, so its trims, speed and keyframes work as a
/// still's do, before the source's start as well as after its end; only
/// what reads the source asks here which part of it that is.
///
/// A looped clip (`ClipLoop`) runs on in the same way, over the part of the
/// source it repeats. When that source runs on by itself too, the clip's
/// loop comes first, and what it gives is a moment of the source's own
/// going round (`ownEnd`).
struct SourceFold: Equatable, Sendable {
    var mode: AfterItsEnd
    /// How long the source is, or the part of it a looped clip repeats;
    /// more than zero.
    var length: CMTime
    /// Where the part a looped clip repeats starts; nil for a source that
    /// runs on by itself, whose rounds start at zero.
    var loopStart: CMTime?
    /// What a looped clip's source does past its own end, where the part
    /// repeated reaches there; nil for one that just ends.
    var ownEnd: OwnEnd?

    struct OwnEnd: Equatable, Sendable {
        var mode: AfterItsEnd
        var length: CMTime
    }

    /// Where the first round starts.
    private var origin: CMTime { loopStart ?? .zero }

    /// The source's own running on, under a looped clip's.
    private var own: SourceFold? { ownEnd.map { SourceFold(mode: $0.mode, length: $0.length) } }

    /// What the source does after its own end, which After Its End sets;
    /// nil for a looped clip of one that just ends.
    var afterItsEnd: AfterItsEnd? { loopStart == nil ? mode : ownEnd?.mode }

    /// The shortest time after which the source starts over, when it does:
    /// one shorter than a frame goes round more than once in it.
    var shortestRound: CMTime? {
        let rounds = (mode == .loop ? [length] : []) + (ownEnd?.mode == .loop ? [ownEnd!.length] : [])
        return rounds.min()
    }

    /// The part of the source there is to show.
    var footage: CMTimeRange {
        CMTimeRange(start: ownEnd == nil ? origin : .zero, duration: ownEnd?.length ?? length)
    }

    /// This fold for times that are already the source's own: what a
    /// looped clip's source does by itself. The part repeated can't be told
    /// from those once the source has gone round inside it.
    var forSourceTimes: SourceFold { own ?? self }

    /// `fold`, a source's own, under the loop of a clip that has one.
    static func looping(_ loop: ClipLoop?, over fold: SourceFold?) -> SourceFold? {
        guard let loop, loop.length > .zero else { return fold }
        var looped = loop.fold
        looped.ownEnd = fold.map { OwnEnd(mode: $0.mode, length: $0.length) }
        return looped
    }

    /// How far before an end a moment still counts as being at it: times
    /// worked out from a speed are rounded, and one a hair before a restart
    /// is meant to be the first frame, not the last.
    static let tolerance = CMTime(value: 1, timescale: 240_000)

    /// How far before the end the last frame is read: well inside it, since
    /// a file's frames are read up to a tick late
    /// (`MediaTrackInfo.videoReadNudge`), and none lasts under 10 ms.
    static let beforeEnd = CMTime(value: 1, timescale: 200)

    /// How many times the source has started over by `time`; negative
    /// before its start.
    func round(at time: CMTime) -> Int {
        var round = Int(clamping: Int64((CMTimeSubtract(time, origin).seconds / length.seconds).rounded(.down)))
        let shifted = CMTimeAdd(time, Self.tolerance)
        if shifted >= start(ofRound: round + 1) { round += 1 }
        if shifted < start(ofRound: round) { round -= 1 }
        return round
    }

    func start(ofRound round: Int) -> CMTime {
        let before = offset(ofRound: round)
        return loopStart.map { CMTimeAdd($0, before) } ?? before
    }

    /// How far a round is from the first.
    private func offset(ofRound round: Int) -> CMTime {
        CMTimeMultiply(length, multiplier: Int32(clamping: round))
    }

    /// The last moment read of it.
    var last: CMTime { CMTimeMaximum(.zero, CMTimeSubtract(length, Self.beforeEnd)) }

    /// The moment of the source shown at `time` of the clip's own source
    /// time; nil where nothing is.
    func time(_ time: CMTime) -> CMTime? {
        let wrapped = withinRound(time)
        guard let own else { return wrapped }
        return wrapped.flatMap(own.time)
    }

    /// The same before the source's own running on is looked at, so in a
    /// looped clip where in an iteration `time` is.
    func withinRound(_ time: CMTime) -> CMTime? {
        let round = round(at: time)
        switch mode {
        case .loop: return CMTimeMaximum(origin, CMTimeSubtract(time, offset(ofRound: round)))
        case .hold: return round < 0 ? .zero : round > 0 ? last : CMTimeMaximum(.zero, time)
        case .stop: return round == 0 ? CMTimeMaximum(.zero, time) : nil
        }
    }

    /// As `time`, with the nearest moment there is in place of nothing.
    func nearest(_ time: CMTime) -> CMTime {
        let wrapped = withinRound(time) ?? (time < .zero ? .zero : last)
        return own?.nearest(wrapped) ?? wrapped
    }

    /// The part of the source a clip trimmed to `start` and `end` shows
    /// some of; nil when that is nothing.
    func used(from start: CMTime, to end: CMTime) -> CMTimeRange? {
        if let own {
            var looped = self
            looped.ownEnd = nil
            return looped.used(from: start, to: end).flatMap { own.used(from: $0.start, to: $0.end) }
        }
        let whole = CMTimeRange(start: origin, duration: length)
        if mode == .loop {
            let first = round(at: start)
            let to = CMTimeSubtract(end, offset(ofRound: first))
            guard let from = withinRound(start), to <= whole.end else { return whole }
            return CMTimeRange(start: from, end: to)
        }
        let within = CMTimeRange(start: start, end: end).intersection(whole)
        if within.isValid, within.duration > .zero { return within }
        guard mode == .hold else { return nil }
        return end <= .zero
            ? CMTimeRange(start: .zero, duration: CMTimeMinimum(length, Self.beforeEnd))
            : CMTimeRange(start: last, end: length)
    }

    /// The clip's source times between `start` and `end` that play `time`
    /// of the source, in order.
    func times(of time: CMTime, from start: CMTime, to end: CMTime) -> [CMTime] {
        guard mode == .loop else { return [time] }
        // Where the part repeated plays it, for a source that goes round
        // by itself.
        let times = own?.times(of: time, from: origin, to: CMTimeAdd(origin, length)) ?? [time]
        return (round(at: start)...max(round(at: start), round(at: end))).flatMap { round in
            times.map { CMTimeAdd($0, offset(ofRound: round)) }
        }
    }

    /// A stretch of the source, and the part of the clip's source time that
    /// plays it. `isHeld` when it is one moment for as long as that lasts.
    struct Stretch: Equatable {
        var source: CMTimeRange
        var from: CMTime
        var to: CMTime
        var isHeld = false
        /// How far the clip's source time is ahead of the source's here,
        /// by the rounds played before it.
        var ahead = CMTime.zero
    }

    /// What plays from `start` to `end` of the clip's source time, in order.
    func stretches(from start: CMTime, to end: CMTime) -> [Stretch] {
        guard let own else { return rounds(from: start, to: end) }
        return rounds(from: start, to: end).flatMap { outer in
            own.rounds(from: outer.source.start, to: outer.source.end).map { inner in
                var stretch = inner
                // The ends are the round's own, so the pieces still meet.
                stretch.from = inner.from == outer.source.start ? outer.from : CMTimeAdd(inner.from, outer.ahead)
                stretch.to = inner.to == outer.source.end ? outer.to : CMTimeAdd(inner.to, outer.ahead)
                stretch.ahead = CMTimeAdd(inner.ahead, outer.ahead)
                return stretch
            }
        }
    }

    /// `stretches`, before the source's own running on is looked at.
    private func rounds(from start: CMTime, to end: CMTime) -> [Stretch] {
        var stretches: [Stretch] = []
        guard mode == .loop else {
            // Cut at its start and its end, where they are inside.
            let cuts = [CMTime.zero, length].filter { $0 > CMTimeAdd(start, Self.tolerance) && CMTimeAdd($0, Self.tolerance) < end }
            for (from, to) in zip([start] + cuts, cuts + [end]) {
                let middle = CMTimeMultiplyByRatio(CMTimeAdd(from, to), multiplier: 1, divisor: 2)
                if middle >= .zero, middle < length {
                    stretches.append(Stretch(
                        source: CMTimeRange(start: CMTimeMaximum(.zero, from), end: CMTimeMinimum(length, to)), from: from, to: to
                    ))
                } else if mode == .hold {
                    stretches.append(Stretch(
                        source: CMTimeRange(start: middle < .zero ? .zero : last, duration: .zero), from: from, to: to, isHeld: true
                    ))
                }
            }
            return stretches
        }
        var from = start
        var round = round(at: start)
        while from < end {
            let next = self.start(ofRound: round + 1)
            // A sliver left before the clip's end is no piece of its own.
            let to = CMTimeAdd(next, Self.tolerance) >= end ? end : next
            // What is a hair before a restart plays from the restart.
            let ahead = offset(ofRound: round)
            stretches.append(Stretch(source: CMTimeRange(
                start: CMTimeMaximum(origin, CMTimeSubtract(from, ahead)),
                end: CMTimeMinimum(CMTimeAdd(origin, length), CMTimeSubtract(to, ahead))
            ), from: from, to: to, ahead: ahead))
            from = to
            round += 1
        }
        return stretches
    }
}

extension MediaClip {
    /// Whether it is an animated picture's frames, which a clip can play on
    /// past their end.
    var isAnimatedPicture: Bool { kind == .video && AnimatedPicture.typeNames.contains(codecName) }
}

extension TimelineClip {
    /// How the clip's source time falls in `media`, the file it plays; nil
    /// for a clip that isn't looped of a file that ends when it ends.
    func sourceFold(in media: MediaClip) -> SourceFold? {
        // A still has nothing to repeat.
        guard media.kind != .image else { return nil }
        let own = media.isAnimatedPicture && media.sourceEnd > .zero
            ? SourceFold(mode: afterItsEnd ?? .loop, length: media.sourceEnd) : nil
        return SourceFold.looping(loop, over: own)
    }

    /// Where in `media`'s file the clip's source time `time` is; nil where
    /// the clip has stopped (`AfterItsEnd.stop`).
    func fileTime(in media: MediaClip, forSourceTime time: CMTime) -> CMTime? {
        guard let fold = sourceFold(in: media) else { return media.fileTime(forSourceTime: time) }
        return fold.time(time).map(media.fileTime(forSourceTime:))
    }

    /// The part of `media`'s original time the clip shows some of.
    func usedRange(of media: MediaClip) -> CMTimeRange? {
        let start = CMTimeMinimum(trimStart, trimEnd), end = CMTimeMaximum(trimStart, trimEnd)
        guard let fold = sourceFold(in: media) else { return CMTimeRange(start: start, end: end) }
        return fold.used(from: start, to: end)
    }
}

extension EditingProject {
    /// What `clip` does after its source's end; nil for a clip that can't
    /// play on past it, or whose source has none.
    func afterItsEnd(of clip: TimelineClip) -> AfterItsEnd? {
        sourceFold(of: clip)?.afterItsEnd
    }

    /// How the source time of a clip that plays on falls in its source: a
    /// looped clip's, or an animated picture's or pattern's own. Nil for a
    /// clip that ends where its source does.
    func sourceFold(of clip: TimelineClip) -> SourceFold? {
        if let pattern = pattern(of: clip) { return patternFold(of: clip, in: pattern) }
        switch clip.source {
        case .media(let id): return mediaClip(id: id).flatMap(clip.sourceFold(in:))
        case .timeline: return SourceFold.looping(clip.loop, over: nil)
        case .adjustment, .graphic: return nil
        }
    }

    /// Sets what the clips do after their source's end, leaving alone those
    /// that can't play on.
    mutating func setAfterItsEnd(_ mode: AfterItsEnd, ofClips ids: some Sequence<UUID>, in timelineID: UUID) {
        for id in ids {
            guard let clip = clipAndLayer(id, in: timelineID)?.clip, afterItsEnd(of: clip) != nil else { continue }
            editClip(id, in: timelineID) { $0.afterItsEnd = mode == .loop ? nil : mode }
        }
    }

    /// How long a source of `clip`'s the trims have to go by: without end
    /// for one that plays on.
    func sourceDuration(of clip: TimelineClip) -> CMTime? {
        // A still pattern has no end to run past.
        sourceFold(of: clip) == nil && pattern(of: clip) == nil ? sourceDuration(for: clip.source) : Self.unboundedLength
    }

    /// How many clips, in every timeline, play the asset.
    func clipCount(ofAsset assetID: UUID) -> Int {
        timelines.reduce(0) { $0 + $1.layers.reduce(0) { $0 + $1.clips.count { $0.source == .media(assetID) } } }
    }

    /// Takes the still `assetID`, an animated picture brought in before the
    /// app played them, as `video`, the same file read as one. Its clips
    /// keep their places and lengths, and loop.
    mutating func reimportAsVideo(_ assetID: UUID, as video: MediaClip) {
        guard let index = clips.firstIndex(id: assetID), clips[index].kind == .image, video.isAnimatedPicture else { return }
        clips[index].kind = video.kind
        clips[index].duration = video.duration
        clips[index].originalDuration = nil
        clips[index].frameRate = video.frameRate
        clips[index].colorSpace = video.colorSpace
        clips[index].codecName = video.codecName
        clips[index].acceptedStamp = video.acceptedStamp
    }
}
