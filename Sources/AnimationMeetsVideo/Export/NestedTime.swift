import AVFoundation
import CoreMedia
import Foundation

// Retimed nested timelines (docs/effects.md, "Time and Shutter"). A nested
// timeline has no footage to play faster, so everything inside it is
// resolved in its own time and carries the way there from root time: its
// pictures' tracks, its clips' stacks and transitions, and its volumes.

/// The way from root time into a retimed nested timeline's time, through
/// every retimed clip it is nested in, and every pattern or looped
/// clip that goes round or is held (`CompositionExporter.flattenNested`). Empty
/// for what is in none: its times are root times.
struct NestedTime: Sendable {
    struct Level: Sendable {
        /// The retimed clip of the nested timeline.
        var clip: TimelineClip
        /// The time outside this level minus the time of the timeline the
        /// clip is in.
        var shift: CMTime
        /// How much of that timeline's time a frame shows: one of its
        /// frames, or inside another retimed clip, what that plays of it.
        /// Backwards, a clip shows the lower end of it.
        var frame: CMTime
        /// Set where the timeline stands still instead, in place of the
        /// clip's own times.
        var held: Held?

        fileprivate func inner(at time: CMTime) -> CMTime {
            if let held { return held.moment }
            return clip.shownSourceTime(atTimelineTime: CMTimeSubtract(time, shift), frame: frame)
        }

        fileprivate func outer(of time: CMTime) -> CMTime {
            let outer = if let held { time <= held.moment ? held.from : held.to } else { clip.timelineTime(forShownSourceTime: time, frame: frame) }
            return CMTimeAdd(outer, shift)
        }
    }

    /// One moment of a timeline shown from `from` to `to` of the one its
    /// clip is in. What is on there then is there throughout, and nothing
    /// else is.
    struct Held: Sendable {
        var moment: CMTime
        var from: CMTime
        var to: CMTime
    }

    /// Outermost first.
    private(set) var levels: [Level] = []

    var isEmpty: Bool { levels.isEmpty }
    var isReversed: Bool { levels.count { $0.held == nil && $0.clip.isReversed } % 2 == 1 }
    /// Whether it passes at one pace throughout.
    var isSteady: Bool { !levels.contains { $0.held == nil && $0.clip.time.speed.isAnimated } }

    /// Puts it all inside another retimed clip.
    mutating func nest(in level: Level) {
        if !levels.isEmpty, level.held == nil {
            // At 50%, a frame shows half of one in there: taken for a whole
            // one, a backwards clip ran out half a frame early. A ramp's is
            // what it shows at its end, where running out would show.
            let clip = level.clip
            // A looped clip's end is an iteration's, not the next one's start.
            let end = clip.loop == nil ? clip.trimEnd : CMTimeSubtract(clip.trimEnd, SourceFold.tolerance)
            let speed = abs(clip.speed(atSource: clip.isReversed ? clip.trimStart : end))
            levels[0].frame = TimelineClip.scaled(level.frame, byPercent: speed)
        }
        levels.insert(level, at: 0)
    }

    /// The nested moment shown at root time `time`.
    func inner(atRoot time: CMTime) -> CMTime {
        levels.reduce(time) { $1.inner(at: $0) }
    }

    /// The root time the nested moment `time` is shown at.
    func root(forInner time: CMTime) -> CMTime {
        levels.reversed().reduce(time) { $1.outer(of: $0) }
    }

    /// The root frames, of `frame` each, that show a moment of `range`
    /// (nested time, end-exclusive). Ranges that meet give runs of frames
    /// that meet, so nested cuts, which seldom fall on a root frame, are
    /// moved to the first frame that shows them. One between two root
    /// frames gives none.
    func frames(showing range: CMTimeRange, frame: CMTime) -> Range<Int64> {
        // A hair, so an edge on a frame but for rounding is on it.
        let hair = 5e-4
        func position(_ time: CMTime) -> Double { root(forInner: time).seconds / frame.seconds }
        let start = position(range.start), end = position(range.end)
        let first = isReversed ? (end + hair).rounded(.down) + 1 : (start - hair).rounded(.up)
        let last = isReversed ? (start + hair).rounded(.down) + 1 : (end - hair).rounded(.up)
        return Int64(first)..<Int64(max(first, last))
    }

    /// `frames(showing:frame:)` as a range of root time.
    func rootRange(showing range: CMTimeRange, frame: CMTime) -> CMTimeRange {
        let frames = frames(showing: range, frame: frame)
        return CMTimeRange(start: Self.time(frames.lowerBound, frame), end: Self.time(frames.upperBound, frame))
    }

    private static func time(_ index: Int64, _ frame: CMTime) -> CMTime {
        CMTimeMultiply(frame, multiplier: Int32(clamping: index))
    }

    /// `piece`, placed in nested time, as it plays in root time.
    func rootPieces(of piece: Placement.Piece, frame: CMTime, forSound: Bool) -> [Placement.Piece] {
        guard piece.duration > .zero else { return [] }
        let end = CMTimeAdd(piece.at, piece.duration)
        // Where, in root time, the pieces it becomes start and end.
        var edges: [CMTime]
        if forSound {
            // Sound isn't on frames. (Backwards, it is silent.)
            guard !isReversed else { return [] }
            let first = root(forInner: piece.at), last = root(forInner: end)
            guard last > first else { return [] }
            edges = [first]
            if !isSteady {
                // A piece too short to stretch joins the one beside it.
                var index = Int64((first.seconds / frame.seconds).rounded(.down)) + 1
                while case let edge = Self.time(index, frame), edge.seconds < last.seconds - 1e-4 {
                    if edge.seconds > first.seconds + 1e-4 { edges.append(edge) }
                    index += 1
                }
            }
            edges.append(last)
        } else {
            let frames = frames(showing: CMTimeRange(start: piece.at, end: end), frame: frame)
            guard !frames.isEmpty else { return [] }
            // As a retimed clip's own footage: a piece for every frame when
            // it ramps or plays backwards (`CompositionExporter.retimedEdges`).
            edges = isSteady && !isReversed
                ? [Self.time(frames.lowerBound, frame), Self.time(frames.upperBound, frame)]
                : (frames.lowerBound...frames.upperBound).map { Self.time($0, frame) }
        }

        let plain = piece.file.duration == piece.duration
        let ratio = piece.file.duration.seconds / piece.duration.seconds
        func inFile(_ length: CMTime) -> CMTime {
            plain ? length : TimelineClip.withoutNanoseconds(CMTimeMultiplyByFloat64(length, multiplier: ratio))
        }
        return zip(edges, edges.dropFirst()).map { a, b in
            let from = CMTimeMinimum(CMTimeMaximum(inner(atRoot: a), piece.at), end)
            let span = isReversed ? .zero : inFile(CMTimeSubtract(inner(atRoot: b), from))
            var file = CMTimeRange(start: CMTimeAdd(piece.file.start, inFile(CMTimeSubtract(from, piece.at))), duration: span)
            if span < CompositionExporter.reversedPieceSpan {
                // Only the moment shown, held (`reversedPieceTimescale`).
                file = CMTimeRange(
                    start: CMTimeConvertScale(file.start, timescale: CompositionExporter.reversedPieceTimescale, method: .roundHalfAwayFromZero),
                    duration: CompositionExporter.reversedPieceSpan
                )
            }
            return Placement.Piece(file: file, at: a, duration: CMTimeSubtract(b, a))
        }
    }
}

extension CompositionExporter {
    /// Puts what was resolved in a retimed nested timeline's own time
    /// inside `clip`, which plays it: its pictures in `nodes`, and its
    /// tracks in `hosts`, whose sound goes on through `outer`.
    static func nest(
        _ nodes: [BuildNode], _ hosts: [TrackHost], in clip: TimelineClip, visible: CMTimeRange,
        offset: CMTime, frameDuration: CMTime, outer: [MixStage]
    ) {
        let level = NestedTime.Level(clip: clip, shift: offset, frame: frameDuration)
        for node in BuildNode.all(in: nodes) { node.stack.nesting.nest(in: level) }
        let edges = retimedEdges(of: clip, over: visible, frameDuration: frameDuration)
        let map = MixTimeMap(
            root: edges.map { CMTimeAdd($0, offset).seconds },
            source: edges.map { clip.sourceTime(atTimelineTime: $0).seconds }
        )
        for host in hosts {
            for placement in host.placements { placement.nesting.nest(in: level) }
            if let map {
                for index in host.volume.indices { host.volume[index].nesting.insert(map, at: 0) }
            }
            host.volume += outer
            // A track is retimed one way: the outermost clip's choice goes
            // for everything in it.
            host.pitch = clip.time.sound == .changePitch ? .varispeed : .spectral
        }
    }

    /// Moves everything inside retimed nested timelines to root time, whose
    /// frames are `frame` long.
    static func settleNested(_ nodes: [BuildNode], _ hosts: [TrackHost], frame: CMTime) {
        for node in BuildNode.all(in: nodes) { node.settle(frame: frame) }
        for host in hosts where host.placements.contains(where: { !$0.nesting.isEmpty }) {
            for placement in host.placements { placement.settle(frame: frame) }
            // Backwards, the last to play comes first.
            host.placements = host.placements.filter { !$0.pieces.isEmpty }.sorted { $0.start < $1.start }
        }
    }
}
