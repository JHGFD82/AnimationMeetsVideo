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
struct SourceFold: Equatable, Sendable {
    var mode: AfterItsEnd
    /// How long the source is, more than zero.
    var length: CMTime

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
        var round = Int(clamping: Int64((time.seconds / length.seconds).rounded(.down)))
        let shifted = CMTimeAdd(time, Self.tolerance)
        if shifted >= start(ofRound: round + 1) { round += 1 }
        if shifted < start(ofRound: round) { round -= 1 }
        return round
    }

    func start(ofRound round: Int) -> CMTime {
        CMTimeMultiply(length, multiplier: Int32(clamping: round))
    }

    /// The last moment read of it.
    var last: CMTime { CMTimeMaximum(.zero, CMTimeSubtract(length, Self.beforeEnd)) }

    /// The moment of the source shown at `time` of the clip's own source
    /// time; nil where nothing is.
    func time(_ time: CMTime) -> CMTime? {
        let round = round(at: time)
        switch mode {
        case .loop: return CMTimeMaximum(.zero, CMTimeSubtract(time, start(ofRound: round)))
        case .hold: return round < 0 ? .zero : round > 0 ? last : CMTimeMaximum(.zero, time)
        case .stop: return round == 0 ? CMTimeMaximum(.zero, time) : nil
        }
    }

    /// As `time`, with the nearest moment there is in place of nothing.
    func nearest(_ time: CMTime) -> CMTime {
        self.time(time) ?? (time < .zero ? .zero : last)
    }

    /// The part of the source a clip trimmed to `start` and `end` shows
    /// some of; nil when that is nothing.
    func used(from start: CMTime, to end: CMTime) -> CMTimeRange? {
        let whole = CMTimeRange(start: .zero, end: length)
        if mode == .loop {
            let first = round(at: start)
            guard let from = time(start), CMTimeSubtract(end, self.start(ofRound: first)) <= length else { return whole }
            return CMTimeRange(start: from, end: CMTimeSubtract(end, self.start(ofRound: first)))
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
        return (round(at: start)...max(round(at: start), round(at: end))).map { CMTimeAdd(time, self.start(ofRound: $0)) }
    }

    /// A stretch of the source, and the part of the clip's source time that
    /// plays it. `isHeld` when it is one moment for as long as that lasts.
    struct Stretch: Equatable {
        var source: CMTimeRange
        var from: CMTime
        var to: CMTime
        var isHeld = false
    }

    /// What plays from `start` to `end` of the clip's source time, in order.
    func stretches(from start: CMTime, to end: CMTime) -> [Stretch] {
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
            let began = self.start(ofRound: round)
            stretches.append(Stretch(source: CMTimeRange(
                start: CMTimeMaximum(.zero, CMTimeSubtract(from, began)),
                end: CMTimeMinimum(length, CMTimeSubtract(to, began))
            ), from: from, to: to))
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
    /// for a file that ends when it ends.
    func sourceFold(in media: MediaClip) -> SourceFold? {
        guard media.isAnimatedPicture, media.sourceEnd > .zero else { return nil }
        return SourceFold(mode: afterItsEnd ?? .loop, length: media.sourceEnd)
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
        sourceFold(of: clip)?.mode
    }

    func sourceFold(of clip: TimelineClip) -> SourceFold? {
        if let pattern = pattern(of: clip) { return patternFold(of: clip, in: pattern) }
        guard case .media(let id) = clip.source, let media = mediaClip(id: id) else { return nil }
        return clip.sourceFold(in: media)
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
