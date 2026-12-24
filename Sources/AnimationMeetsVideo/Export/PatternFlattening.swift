import AVFoundation
import CoreMedia
import Foundation

// Resolving the timeline a nested clip plays. A pattern's plays on past its
// end, and a looped clip repeats a part of any timeline (docs/clip-loop.md),
// so those are taken in parts: each time round is the timeline in its own
// time, put in its place by a level of `NestedTime`, and all the rounds
// share the tracks and volumes of the first (docs/pattern-designer.md, "On
// the timeline").
extension CompositionExporter {
    /// A stretch of a nested clip's time, with what its timeline draws in it.
    struct NestedPart {
        /// In the time of the timeline the clip is in.
        var range: CMTimeRange
        var children: [BuildNode]
        /// Set for a pattern.
        var pattern: BuildPattern?
    }

    /// The timeline `nested` as `clip` plays it over `visible` of
    /// `timeline`, the one the clip is in, whose time is root time less
    /// `offset`; its tracks play through `outer`.
    static func flattenNested(
        _ nested: Timeline, clip: TimelineClip, project: EditingProject, visiting: Set<UUID>, nesting: NestingLimit,
        visible: CMTimeRange, offset: CMTime, in timeline: Timeline, outer: [MixStage], owner: UUID, silent: Bool
    ) async throws -> (parts: [NestedPart], hosts: [TrackHost]) {
        guard nested.isPattern || clip.loop != nil else {
            // Nested time = this timeline's time - clip.startOffset + clip.trimStart.
            let shift = CMTimeSubtract(clip.startOffset, clip.trimStart)
            // Retimed, it is resolved in its own time, and what comes of it
            // is put inside the clip (`nest`).
            let retimed = clip.isRetimed
            let window: CMTimeRange
            if retimed {
                let a = clip.sourceTime(atTimelineTime: visible.start), b = clip.sourceTime(atTimelineTime: visible.end)
                window = CMTimeRange(start: CMTimeMinimum(a, b), end: CMTimeMaximum(a, b))
            } else {
                window = CMTimeRange(start: CMTimeSubtract(visible.start, shift), duration: visible.duration)
            }
            var inner: [TrackHost] = []
            let children = try await flatten(
                project: project, timelineID: nested.id, visiting: visiting, nesting: nesting,
                window: window, offset: retimed ? .zero : CMTimeAdd(offset, shift), outerVolume: retimed ? [] : outer,
                rootClipID: owner, silent: silent, hosts: &inner
            )
            if retimed {
                nest(children, inner, in: clip, visible: visible, offset: offset, frameDuration: timeline.frameDuration, outer: outer)
            }
            return ([NestedPart(range: visible, children: children)], inner)
        }

        let pieces = roundPieces(of: clip, playing: nested, project: project, visible: visible, frame: timeline.frameDuration)
        var parts: [NestedPart] = []
        var tracks: [TrackHost] = []
        // Where each round of its sound plays, for its volumes to follow.
        var root: [Double] = [], source: [Double] = []
        let center = CGPoint(x: nested.frameSize.width / 2, y: nested.frameSize.height / 2)
        let wasRepeating = nesting.isRepeating
        defer { nesting.isRepeating = wasRepeating }
        for (index, piece) in pieces.enumerated() {
            nesting.isRepeating = wasRepeating || index > 0
            try Task.checkCancellation()
            // A pattern's cell is one more thing on it.
            let cellClip = nested.isPattern ? nested.cellClip : nil
            if cellClip != nil { try nesting.countClip() }
            let isSilent = silent || piece.held != nil
            var inner: [TrackHost] = []
            let children = try await flatten(
                project: project, timelineID: nested.id, visiting: visiting, nesting: nesting,
                window: piece.window, offset: .zero, outerVolume: [], rootClipID: owner, silent: isSilent, hosts: &inner
            )
            let cell = cellClip.map { cellClip in
                BuildNode(
                    content: .graphic,
                    stack: ClipStack(clip: cellClip, center: center, shift: .zero, colorSpace: nested.colorSpace, frameDuration: nested.frameDuration),
                    range: .invalid, owner: owner, layerID: UUID()
                )
            }
            let level = NestedTime.Level(clip: piece.clip, shift: offset, frame: timeline.frameDuration, held: piece.held)
            for node in BuildNode.all(in: children + [cell].compactMap { $0 }) { node.stack.nesting.nest(in: level) }
            for host in inner {
                for placement in host.placements { placement.nesting.nest(in: level) }
            }
            if !isSilent {
                let edges = retimedEdges(of: piece.clip, over: piece.range, frameDuration: timeline.frameDuration)
                root += edges.map { CMTimeAdd($0, offset).seconds }
                source += edges.map { piece.clip.sourceTime(atTimelineTime: $0).seconds }
            }
            share(&tracks, with: inner)
            parts.append(NestedPart(range: piece.range, children: children, pattern: cell.map { cell in
                BuildPattern(
                    layout: nested.pattern?.layout ?? .grid, cell: cell, outerFrame: timeline.frameSize, cutLayers: nested.cutLayers,
                    plainLayers: nested.plainLayers, stillLayers: nested.stillLayers,
                    dimsNeighbors: nested.pattern?.dimsNeighbors == true, waveDuration: nested.waveDuration
                )
            }))
        }
        let map = MixTimeMap(root: root, source: source)
        for host in tracks {
            if let map {
                for index in host.volume.indices { host.volume[index].nesting.insert(map, at: 0) }
            }
            host.volume += outer
            if clip.isRetimed { host.pitch = clip.time.sound == .changePitch ? .varispeed : .spectral }
        }
        return (parts, tracks)
    }

    /// Puts what a later round plays on the tracks of the rounds before it,
    /// which it can't overlap: a track for each time round would be
    /// hundreds in a long clip. Sound goes where the same volumes are.
    private static func share(_ tracks: inout [TrackHost], with later: [TrackHost]) {
        var taken: Set<Int> = []
        let earlier = tracks.count
        for host in later {
            let sounds = host.placements.contains(where: \.includesAudio)
            let free = (0..<earlier).first { index in
                guard !taken.contains(index) else { return false }
                let track = tracks[index]
                return track.placements.contains(where: \.includesAudio) == sounds && (!sounds || (track.volume == host.volume && track.pitch == host.pitch))
            }
            if let free {
                taken.insert(free)
                tracks[free].placements += host.placements
            } else {
                tracks.append(host)
            }
        }
    }

    /// A stretch of a clip that plays one time round of its timeline, or
    /// holds one moment of it.
    private struct RoundPiece {
        /// In the time of the timeline the clip is in.
        var range: CMTimeRange
        /// What of the nested timeline plays, in its time.
        var window: CMTimeRange
        /// The clip as it would be if this round were the only one.
        var clip: TimelineClip
        var held: NestedTime.Held?
    }

    private static func roundPieces(
        of clip: TimelineClip, playing nested: Timeline, project: EditingProject, visible: CMTimeRange, frame: CMTime
    ) -> [RoundPiece] {
        func held(_ moment: CMTime, over range: CMTimeRange) -> RoundPiece {
            // From its start, for what is drawn from earlier moments.
            let end = CMTimeMinimum(nested.duration, CMTimeAdd(moment, SourceFold.beforeEnd))
            return RoundPiece(
                range: range, window: CMTimeRange(start: .zero, end: end), clip: clip,
                held: NestedTime.Held(moment: moment, from: range.start, to: range.end)
            )
        }
        guard nested.hasContent else { return [] }
        // A still pattern is the same at every moment.
        guard let fold = project.sourceFold(of: clip) else { return [held(.zero, over: visible)] }

        let first = clip.sourceTime(atTimelineTime: visible.start), last = clip.sourceTime(atTimelineTime: visible.end)
        let low = CMTimeMinimum(first, last), high = CMTimeMaximum(first, last)
        guard high > low else { return [] }
        let speeds = [clip.time.speed.value] + clip.time.speed.keyframes.map(\.value)
        let fastest = (speeds.map(abs).max() ?? 100) / 100
        if let round = fold.shortestRound, round.seconds < frame.seconds * fastest {
            // Round more than once a frame: only the moment each frame
            // starts at is seen.
            return everyFrame(of: visible, frameDuration: frame).compactMap { from, to in
                fold.time(clip.shownSourceTime(atTimelineTime: from, frame: frame)).map { held($0, over: CMTimeRange(start: from, end: to)) }
            }
        }

        /// Where in the timeline source time `time` plays: backwards, the
        /// first frame that shows what is before it (`shownSourceTime`).
        func placed(_ time: CMTime) -> CMTime {
            if time == low { return clip.isReversed ? visible.end : visible.start }
            if time == high { return clip.isReversed ? visible.start : visible.end }
            let at = clip.timelineTime(forSourceTime: time)
            guard clip.isReversed else { return at }
            return CMTimeMultiply(frame, multiplier: Int32(clamping: Int64((at.seconds / frame.seconds + 5e-4).rounded(.down))))
        }
        return fold.stretches(from: low, to: high).compactMap { stretch in
            let a = placed(stretch.from), b = placed(stretch.to)
            let range = CMTimeRange(start: CMTimeMinimum(a, b), end: CMTimeMaximum(a, b)).intersection(visible)
            guard range.isValid, range.duration > .zero else { return nil }
            if stretch.isHeld { return held(stretch.source.start, over: range) }
            var round = TimelineClip(
                source: clip.source, startOffset: clip.startOffset, trimStart: CMTimeSubtract(clip.trimStart, stretch.ahead),
                trimEnd: CMTimeSubtract(clip.trimEnd, stretch.ahead), streams: clip.streams
            )
            round.time = clip.time
            round.time.speed = clip.time.speed.shifted(by: CMTimeMultiply(stretch.ahead, multiplier: -1))
            // Its speed repeats in each iteration, wherever the round is.
            if clip.time.speed.isAnimated, let loop = clip.loop {
                round.loop = ClipLoop(start: CMTimeSubtract(loop.start, stretch.ahead), length: loop.length)
            }
            return RoundPiece(range: range, window: stretch.source, clip: round)
        }
    }
}
