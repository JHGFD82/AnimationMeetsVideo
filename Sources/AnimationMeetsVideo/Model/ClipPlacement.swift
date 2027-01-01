import CoreMedia
import Foundation

// MARK: - Frame grid

extension Timeline {
    enum FrameRounding {
        case nearest, up, down
    }

    /// `time` moved onto this timeline's frame grid. Works in exact integer
    /// frame counts, so a time already on a frame stays exactly on it even
    /// at NTSC rates, where frame lengths aren't whole in any decimal unit.
    func frameAligned(_ time: CMTime, _ rounding: FrameRounding) -> CMTime {
        Self.frameAligned(time, toFramesOf: frameDuration, rounding)
    }

    /// `time` moved onto the grid of frames `frame` long that starts at
    /// zero, in exact integer frame counts as `frameAligned(_:_:)` does.
    static func frameAligned(_ time: CMTime, toFramesOf frame: CMTime, _ rounding: FrameRounding) -> CMTime {
        guard time.isNumeric else { return .zero }
        let method: CMTimeRoundingMethod = switch rounding {
        case .nearest: .roundHalfAwayFromZero
        case .up: .roundTowardPositiveInfinity
        case .down: .roundTowardNegativeInfinity
        }
        let ticks = CMTimeConvertScale(time, timescale: frame.timescale, method: method).value
        let index: Int64 = switch rounding {
        case .down: Self.floorDivide(ticks, frame.value)
        case .up: -Self.floorDivide(-ticks, frame.value)
        case .nearest: Self.floorDivide(2 * ticks + frame.value, 2 * frame.value)
        }
        return CMTime(value: index * frame.value, timescale: frame.timescale)
    }

    private static func floorDivide(_ value: Int64, _ divisor: Int64) -> Int64 {
        let quotient = value / divisor
        return (value % divisor != 0 && (value < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }

    /// Where a clip edge may sit. Clips with pictures stay on whole frames;
    /// audio is free to sit between them, down to `audioPlacementTimescale`.
    func placementTime(_ time: CMTime, _ rounding: FrameRounding, frameLocked: Bool) -> CMTime {
        if frameLocked { return frameAligned(time, rounding) }
        let method: CMTimeRoundingMethod = switch rounding {
        case .nearest: .roundHalfAwayFromZero
        case .up: .roundTowardPositiveInfinity
        case .down: .roundTowardNegativeInfinity
        }
        return CMTimeConvertScale(time, timescale: EditingProject.audioPlacementTimescale, method: method)
    }
}

// MARK: - Moving and trimming

extension EditingProject {
    /// How finely audio clips can be placed: one sample at 48 kHz.
    static let audioPlacementTimescale: CMTimeScale = 48_000

    /// Whether a clip's edges lock to the timeline's frames. Everything with
    /// pictures does, so a moved or trimmed clip never starts between two
    /// frames; only audio (including sound detached from a video) moves
    /// freely.
    func isFrameLocked(_ clip: TimelineClip) -> Bool {
        resolvedInfo(for: clip.source) == nil || playsVideo(clip)
    }

    /// The shortest a trim can make a clip: one frame for pictures, a
    /// twentieth of a second for audio.
    func minimumDuration(of clip: TimelineClip, in timeline: Timeline) -> CMTime {
        isFrameLocked(clip) ? timeline.frameDuration : CMTime(value: 1, timescale: 20)
    }

    /// `clip` with its trailing edge trimmed to cover a whole number of the
    /// timeline's frames, if it has pictures. Sources rarely last a whole
    /// number of frames at the timeline's rate, and a clip that doesn't
    /// ends between two frames, where no neighbor can meet it: placement
    /// rounds the neighbor onto the next frame, leaving a sliver of gap
    /// and no cut to join with a transition. Under half a frame it is left
    /// alone, unless it is retimed (`fillingOneFrame`).
    ///
    /// The number of frames is the nearest, a half frame rounding up, for
    /// a clip at a steady speed and a ramped one alike, or a frame less when
    /// the footage runs out first. Its speed still decides which moment of
    /// the source each frame shows; the count decides how many there are.
    /// The length is then exactly that many frames (code-review-notes.md,
    /// F140): a length a hair past a frame ended where an export wrote a
    /// frame more.
    func coveringWholeFrames(_ clip: TimelineClip, in timeline: Timeline) -> TimelineClip {
        guard isFrameLocked(clip) else { return clip }
        let clip = clip.withoutNanosecondTrims
        let nearest = timeline.frameAligned(clip.placedDuration, .nearest)
        guard nearest > .zero else { return fillingOneFrame(clip, in: timeline) }
        if CMTimeCompare(nearest, clip.placedDuration) == 0 { return clip }
        let lasting = exactlyLasting(clip, nearest)
        if fitsFootage(lasting), keepsInPoint(lasting, of: clip) { return lasting }
        let down = timeline.frameAligned(clip.placedDuration, .down)
        guard down > .zero else { return fillingOneFrame(clip, in: timeline) }
        return exactlyLasting(clip, down)
    }

    /// A retimed clip that came out under a frame, lasting one frame: sped
    /// up that far it ended between two, and nothing could meet it. It
    /// plays on past its out point; backwards it starts later in the source
    /// instead, so its one frame still shows its in point. Other clips, and
    /// one without the footage, are left alone.
    private func fillingOneFrame(_ clip: TimelineClip, in timeline: Timeline) -> TimelineClip {
        guard clip.isRetimed, clip.placedDuration > .zero else { return clip }
        let frame = timeline.frameDuration
        let filled = clip.isReversed ? startingLater(clip, lasting: frame) : exactlyLasting(clip, frame)
        return fitsFootage(filled) && CMTimeCompare(filled.placedDuration, frame) == 0 ? filled : clip
    }

    /// A backwards `clip` lasting `length` from the same place on the
    /// timeline, what it gains taken from later in the source, so it still
    /// ends on its in point. A frame shows the lower end of its span, so
    /// lengthened by less than a frame it shows nothing past its out point
    /// either.
    private func startingLater(_ clip: TimelineClip, lasting length: CMTime) -> TimelineClip {
        var later = clip.withoutNanosecondTrims
        later.setLeadingEdge(at: CMTimeSubtract(later.endOffset, length))
        later.startOffset = clip.startOffset
        return later
    }

    /// Whether `lasting`, `clip` made longer or shorter, still starts its
    /// source at `clip`'s in-point or after it. Forwards, a clip rounded up
    /// a frame plays past its out-point, but its last frame still shows a
    /// moment before it. Backwards, the trailing edge is the in-point, and
    /// a frame shows the lower end of its span: rounded up, its last frame
    /// showed footage from before the in-point, on a scene cut a frame of
    /// the shot before. A backwards clip rounds down instead.
    func keepsInPoint(_ lasting: TimelineClip, of clip: TimelineClip) -> Bool {
        !clip.isReversed || CMTimeCompare(lasting.trimStart, clip.trimStart) >= 0
    }

    /// Whether `clip`'s trim lies inside its footage.
    func fitsFootage(_ clip: TimelineClip) -> Bool {
        hasEndlessSource(clip) || (sourceDuration(of: clip).map { clip.trimEnd <= $0 && clip.trimStart >= .zero } ?? true)
    }

    /// `clip` lasting `length` on the timeline, exactly, from its in point
    /// (its out point when backwards). `TimelineClip.settled` makes up what
    /// rounding leaves over. Trims saved in nanoseconds (Double arithmetic
    /// in older builds left them) can't be added to a length in frames
    /// exactly, so they are taken off them first: an in point a nanosecond
    /// off a source frame goes onto it.
    func exactlyLasting(_ clip: TimelineClip, _ length: CMTime) -> TimelineClip {
        clip.withoutNanosecondTrims.lasting(length)
    }

    /// A clip `alignClipLengthsToFrames` changed: its length before and after.
    struct LengthAlignment: Equatable, Sendable {
        var clipID: UUID
        var before: CMTime
        var after: CMTime
    }

    /// Trims every clip with pictures to whole frames, for projects saved
    /// before clips were created that way, or before retimed lengths were
    /// exact (F140). See `coveringWholeFrames`. Returns the clips it changed.
    @discardableResult
    mutating func alignClipLengthsToFrames() -> [LengthAlignment] {
        var changed: [LengthAlignment] = []
        for t in timelines.indices {
            let timeline = timelines[t]
            for l in timeline.layers.indices {
                timelines[t].layers[l].clips = timeline.layers[l].clips.map { clip in
                    let aligned = coveringWholeFrames(clip, in: timeline)
                    if CMTimeCompare(aligned.placedDuration, clip.placedDuration) != 0 {
                        changed.append(LengthAlignment(clipID: clip.id, before: clip.placedDuration, after: aligned.placedDuration))
                    }
                    return aligned
                }
            }
        }
        return changed
    }

    /// A clip `alignClipStartsToFrames` moved: where it started before and after.
    struct StartAlignment: Equatable, Sendable {
        var clipID: UUID
        var before: CMTime
        var after: CMTime
    }

    /// Puts every clip with pictures that starts between two frames on the
    /// nearest one, for projects saved with clips moved off them (F163: a
    /// ripple moved clips by part of a frame, and each one's first frame
    /// showed what was under it), and writes starts kept in nanoseconds
    /// exactly on their frames. A clip never moves back over the end of
    /// the one before it on its layer; it goes to the next frame instead.
    /// Sound is left where it is. Run before `alignClipLengthsToFrames`,
    /// which keeps a clip's start. Returns the clips it moved.
    @discardableResult
    mutating func alignClipStartsToFrames() -> [StartAlignment] {
        var moved: [StartAlignment] = []
        for t in timelines.indices {
            let timeline = timelines[t]
            for l in timeline.layers.indices {
                let clips = timeline.layers[l].clips
                var previousEnd: CMTime?
                for c in clips.indices.sorted(by: { clips[$0].startOffset < clips[$1].startOffset }) {
                    let clip = clips[c]
                    defer { previousEnd = CMTimeMaximum(previousEnd ?? clip.endOffset, timelines[t].layers[l].clips[c].endOffset) }
                    guard isFrameLocked(clip) else { continue }
                    var start = CMTimeMaximum(.zero, timeline.frameAligned(clip.startOffset, .nearest))
                    if let previousEnd, start < previousEnd, clip.startOffset >= previousEnd {
                        start = timeline.frameAligned(previousEnd, .up)
                    }
                    guard CMTimeCompare(start, clip.startOffset) != 0 else { continue }
                    timelines[t].layers[l].clips[c].startOffset = start
                    moved.append(StartAlignment(clipID: clip.id, before: clip.startOffset, after: start))
                }
            }
        }
        return moved
    }

    /// Puts what is on a timeline back on its frames, after its frame rate
    /// changed: the edges of clips with pictures (only the start of a
    /// retimed one), transition lengths, layer volume keyframes and sections
    /// each go to the nearest frame. Edges that met
    /// still meet, since they round alike. A clip keeps at least a frame
    /// and no more than its footage; a section keeps at least a frame and
    /// stays clear of the one before. Keyframes that land on one frame
    /// merge, keeping the later. Audio clips stay where they are.
    mutating func alignToFrames(timeline id: UUID) {
        guard let tIndex = timelines.firstIndex(id: id) else { return }
        let project = self
        let timeline = timelines[tIndex]
        let frame = timeline.frameDuration
        func nearest(_ time: CMTime) -> CMTime { CMTimeMaximum(.zero, timeline.frameAligned(time, .nearest)) }

        // Main's music stays as it is when another timeline's rate changes.
        for lIndex in timeline.layers.indices where timeline.layers[lIndex].shared == nil {
            var layer = timeline.layers[lIndex]
            layer.clips = layer.clips.map { original in
                var clip = original
                if project.isFrameLocked(clip), clip.isRetimed {
                    // Both edges go to the nearest frame, as other clips'
                    // do, so edges that met still meet, and the length is
                    // a whole number of the new frames (F140); where the
                    // footage doesn't reach, the nearest that fits.
                    let start = nearest(clip.startOffset)
                    let end = CMTimeMaximum(nearest(clip.endOffset), CMTimeAdd(start, frame))
                    clip.startOffset = start
                    let length = CMTimeSubtract(end, start)
                    var lasting = project.exactlyLasting(clip, length)
                    // A backwards clip a hair short of its frames takes the
                    // rest from later in the source: cut to a frame less,
                    // it left a blank one before the clip it met.
                    if !project.keepsInPoint(lasting, of: clip) {
                        let later = project.startingLater(clip, lasting: length)
                        if CMTimeCompare(later.placedDuration, length) == 0 { lasting = later }
                    }
                    clip = project.fitsFootage(lasting) && project.keepsInPoint(lasting, of: clip)
                        ? lasting : project.coveringWholeFrames(clip, in: timeline)
                } else if project.isFrameLocked(clip) {
                    let start = nearest(clip.startOffset)
                    var end = CMTimeMaximum(nearest(clip.endOffset), CMTimeAdd(start, frame))
                    if let length = project.sourceDuration(of: clip) {
                        let footage = timeline.frameAligned(CMTimeSubtract(length, clip.trimStart), .down)
                        end = CMTimeMinimum(end, CMTimeAdd(start, CMTimeMaximum(frame, footage)))
                    }
                    clip.startOffset = start
                    clip.trimEnd = CMTimeAdd(clip.trimStart, CMTimeSubtract(end, start))
                }
                for edge in [TransitionEdge.leading, .trailing] {
                    guard var transition = clip.transition(at: edge) else { continue }
                    transition.duration = CMTimeMaximum(frame, nearest(transition.duration))
                    transition.lead = CMTimeMinimum(nearest(transition.lead), transition.duration)
                    clip.setTransition(transition, at: edge)
                }
                return clip
            }
            // Clips' keyframes count in their source's time, which a new
            // rate doesn't change; a layer's volume and pan count in the
            // timeline's.
            layer.volume.moveKeyframeTimes(nearest)
            layer.pan.moveKeyframeTimes(nearest)
            timelines[tIndex].layers[lIndex] = layer
        }

        timelines[tIndex].pattern?.changeEffects { effect in
            for c in effect.controls.indices { effect.controls[c].number.moveKeyframeTimes(nearest) }
        }

        var previousEnd = CMTime.zero
        timelines[tIndex].sections = timeline.sections.map { original in
            var section = original
            section.start = CMTimeMaximum(nearest(section.start), previousEnd)
            section.end = CMTimeMaximum(nearest(section.end), CMTimeAdd(section.start, frame))
            for m in section.markers.indices {
                section.markers[m].time = CMTimeSubtract(nearest(CMTimeAdd(original.start, section.markers[m].time)), section.start)
            }
            previousEnd = section.end
            return section
        }
        for m in timeline.markers.indices { timelines[tIndex].markers[m].time = nearest(timeline.markers[m].time) }
    }

    func placementContext(_ id: UUID, in timelineID: UUID, layer layerID: UUID)
        -> (timeline: Timeline, clip: TimelineClip, others: [TimelineClip])?
    {
        guard let timeline = timeline(id: timelineID),
              let layer = timeline.layer(id: layerID),
              let clip = layer.clips.first(id: id)
        else {
            return nil
        }
        return (timeline, clip, layer.clips.filter { $0.id != id })
    }

    /// Where a clip asked to start at `proposedStart` lands, on its own
    /// layer or on `targetLayerID` (nil if that layer is the wrong kind for
    /// it), and what moves aside for it. It lands
    /// where it was dropped: never before zero, on a frame if it has
    /// pictures, and dropped inside another clip it goes to that clip's
    /// nearer edge, so a clip can go between two others or before the
    /// first. When it doesn't fit there, everything on the layer from the
    /// landing point on moves right just far enough to make room, keeping
    /// the gaps between those clips. Clips tied to the music never move for
    /// it: see `insertion`. Its own layer always has the place it came
    /// from; another without room is nil. The timeline shows this while
    /// dragging, so the drop lands where the clip was shown.
    ///
    /// `copying`, the clip stays where it is and a copy lands: one tied to
    /// the music is in the way like any other, and its own layer can be
    /// without room too.
    func resolvedMove(
        ofMoving id: UUID,
        in timelineID: UUID,
        layer layerID: UUID,
        onto targetLayerID: UUID? = nil,
        to proposedStart: CMTime,
        copying: Bool = false
    ) -> ClipMove? {
        guard let (timeline, moving, sameLayer) = placementContext(id, in: timelineID, layer: layerID) else { return nil }
        let others: [TimelineClip]
        var ownStart: CMTime?
        if let targetLayerID, targetLayerID != layerID {
            guard let target = timeline.layer(id: targetLayerID), layer(target, accepts: moving) else { return nil }
            others = target.clips
        } else {
            others = copying && moving.isHeldByMusic ? sameLayer + [moving] : sameLayer
            if !copying { ownStart = moving.startOffset }
        }
        return insertion(
            lasting: moving.placedDuration, frameLocked: isFrameLocked(moving), among: others, in: timeline, at: proposedStart,
            earliest: timeline.layer(id: targetLayerID ?? layerID)?.earliestStart ?? .zero, ownStart: ownStart
        )
    }

    /// Where something `length` long, asked to start at `proposedStart`,
    /// lands among `others` on a layer, and what moves aside for it, by the
    /// rule `resolvedMove` describes. Shared by moving a clip and by
    /// dropping media from the browser, so both land alike.
    ///
    /// Clips tied to the music stay on their moments of it: where making
    /// room would move one, nothing moves, and it goes to the nearest gap
    /// it fits in (`gapStart`). That gap has to be beside the clip it was
    /// dropped in, or overlap where it was dropped; nil without one, since
    /// it would land out of sight of the pointer. `ownStart`, where a clip
    /// moving on its own layer was, is always such a gap.
    func insertion(
        lasting length: CMTime, frameLocked locked: Bool, among others: [TimelineClip], in timeline: Timeline, at proposedStart: CMTime,
        earliest: CMTime = .zero, ownStart: CMTime? = nil
    ) -> ClipMove? {
        let (asked, under, start) = insertionStart(frameLocked: locked, among: others, in: timeline, at: proposedStart, earliest: earliest)
        let followers = others.filter { $0.startOffset >= start }
        guard let next = followers.map(\.startOffset).min() else {
            return ClipMove(start: start, pushFrom: start, push: .zero)
        }
        var push = CMTimeMaximum(.zero, CMTimeSubtract(CMTimeAdd(start, length), next))
        // Pushed clips with pictures must stay on frames.
        if push > .zero, followers.contains(where: isFrameLocked) {
            push = timeline.frameAligned(push, .up)
        }
        if push > .zero, followers.contains(where: \.isHeldByMusic) {
            guard let gap = gapStart(
                lasting: length, frameLocked: locked, among: others, in: timeline, near: asked, earliest: earliest, ownStart: ownStart
            ) else { return nil }
            let isBesideIt = under.map {
                gap == timeline.placementTime($0.endOffset, .up, frameLocked: locked)
                    || gap == timeline.placementTime(CMTimeSubtract($0.startOffset, length), .down, frameLocked: locked)
            } ?? false
            guard ownStart != nil || isBesideIt || CMTimeAbsoluteValue(CMTimeSubtract(gap, asked)) < length else { return nil }
            return ClipMove(start: gap, pushFrom: gap, push: .zero)
        }
        return ClipMove(start: start, pushFrom: start, push: push)
    }

    /// Where something asked to start at `proposedStart` starts, before
    /// anything moves aside: there, or at the nearer edge of the clip it is
    /// `under`.
    private func insertionStart(
        frameLocked locked: Bool, among others: [TimelineClip], in timeline: Timeline, at proposedStart: CMTime, earliest: CMTime = .zero
    ) -> (asked: CMTime, under: TimelineClip?, start: CMTime) {
        let asked = timeline.placementTime(CMTimeMaximum(earliest, proposedStart), .nearest, frameLocked: locked)
        guard let under = others.first(where: { $0.startOffset < asked && asked < $0.endOffset }) else { return (asked, nil, asked) }
        let toStart = CMTimeSubtract(asked, under.startOffset)
        let toEnd = CMTimeSubtract(under.endOffset, asked)
        return (asked, under, toStart < toEnd ? under.startOffset : timeline.placementTime(under.endOffset, .up, frameLocked: locked))
    }

    /// Stills in a row, cut short to the room there is where they would go
    /// (`insertion`) up to the next clip, so nothing has to move for them: a
    /// still's length is only how long it was taken to be wanted. Each
    /// keeps its share, and a frame at least. Nil where they fit already, or
    /// there is no room for a frame of each.
    func stillsCutToRoom(_ stills: [TimelineClip], among others: [TimelineClip], in timeline: Timeline, at proposedStart: CMTime) -> [TimelineClip]? {
        let start = insertionStart(frameLocked: true, among: others, in: timeline, at: proposedStart).start
        guard let next = others.map(\.startOffset).filter({ $0 >= start }).min() else { return nil }
        let frame = timeline.frameDuration
        func frames(_ time: CMTime) -> Int { Int((time.seconds / frame.seconds).rounded()) }
        let room = frames(timeline.frameAligned(CMTimeSubtract(next, start), .down))
        let lengths = stills.map { max(1, frames($0.placedDuration)) }, whole = lengths.reduce(0, +)
        guard room >= stills.count, whole > room else { return nil }
        // To where its share of the room ends, a frame on from the last.
        var cut = stills, taken = 0, before = 0
        for index in stills.indices {
            before += lengths[index]
            let left = stills.count - index - 1
            let end = min(max(taken + 1, before * room / whole), room - left)
            cut[index].trimEnd = CMTimeAdd(cut[index].trimStart, CMTimeMultiply(frame, multiplier: Int32(end - taken)))
            taken = end
        }
        return cut
    }

    /// The start nearest `asked` where something `length` long fits between
    /// `others`, none of them moving: the earlier of two as near. Nil only
    /// where nothing is free, which after the last of them always is.
    private func gapStart(
        lasting length: CMTime, frameLocked locked: Bool, among others: [TimelineClip], in timeline: Timeline, near asked: CMTime,
        earliest: CMTime, ownStart: CMTime?
    ) -> CMTime? {
        // Where it was fits however its edges were rounded.
        var best = ownStart
        func consider(_ start: CMTime) {
            guard let known = best else { return best = start }
            let (new, old) = (CMTimeAbsoluteValue(CMTimeSubtract(start, asked)), CMTimeAbsoluteValue(CMTimeSubtract(known, asked)))
            if new < old || new == old && start < known { best = start }
        }
        var free = earliest
        for clip in others.sorted(by: { $0.startOffset < $1.startOffset }) {
            let lower = timeline.placementTime(free, .up, frameLocked: locked)
            let upper = timeline.placementTime(CMTimeSubtract(clip.startOffset, length), .down, frameLocked: locked)
            if lower <= upper { consider(CMTimeMinimum(CMTimeMaximum(asked, lower), upper)) }
            free = CMTimeMaximum(free, clip.endOffset)
        }
        consider(CMTimeMaximum(asked, timeline.placementTime(free, .up, frameLocked: locked)))
        return best
    }

    /// Where a moved clip lands; see `resolvedMove`.
    func resolvedStart(
        ofMoving id: UUID,
        in timelineID: UUID,
        layer layerID: UUID,
        onto targetLayerID: UUID? = nil,
        to proposedStart: CMTime
    ) -> CMTime? {
        resolvedMove(ofMoving: id, in: timelineID, layer: layerID, onto: targetLayerID, to: proposedStart)?.start
    }

    /// The clip after dragging its leading edge toward `proposedTrimStart`.
    /// The clip's end stays put while its start follows the trim: it can't
    /// reveal frames before the source's own start, cross zero, run into
    /// the previous clip, or shrink below the minimum length. Given the
    /// assets' scores, it also can't reach into the scene before the one
    /// its first frame is in (see `trimFootage(of:sceneTracks:)`).
    ///
    /// A source with no footage to run out of (shapes, text, an adjustment
    /// or a still) has no start either: its start can be drawn out past
    /// it, leaving the trim before zero in the source. The source keeps
    /// its place on the timeline, so its keyframes stay where they are.
    ///
    /// Nil for a looped clip, as for `resolvedTrimEnd`: its trims aren't
    /// footage, and a trim breaks an iteration off it (`resolvedLoopTrim`).
    func resolvedTrimStart(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, to proposedTrimStart: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> TimelineClip? {
        guard let (timeline, clip, others) = placementContext(id, in: timelineID, layer: layerID), clip.loop == nil else { return nil }
        let locked = isFrameLocked(clip)
        var lowest = timeline.layer(id: layerID)?.earliestStart ?? .zero
        if let footage = footageStart(of: clip, sceneTracks: sceneTracks) {
            lowest = CMTimeMaximum(lowest, footage)
        }
        if let previousEnd = others.filter({ $0.endOffset <= clip.startOffset }).map(\.endOffset).max() {
            lowest = CMTimeMaximum(lowest, previousEnd)
        }
        let highest = CMTimeSubtract(clip.endOffset, minimumDuration(of: clip, in: timeline))
        let lower = timeline.placementTime(lowest, .up, frameLocked: locked)
        let upper = timeline.placementTime(highest, .down, frameLocked: locked)
        guard upper >= lower else { return nil }

        let proposedStart = clip.timelineTime(forSourceTime: proposedTrimStart)
        let start = timeline.placementTime(proposedStart, .nearest, frameLocked: locked)
        let newStart = CMTimeMinimum(CMTimeMaximum(start, lower), upper)
        var trimmed = clip
        trimmed.setLeadingEdge(at: newStart)
        return trimmed
    }

    /// The clip after dragging its trailing edge toward `proposedTrimEnd`.
    /// The start stays put; the end is bounded by the source's length, the
    /// next clip and the minimum length, and given the assets' scores, by
    /// the end of the scene its last frame is in.
    func resolvedTrimEnd(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, to proposedTrimEnd: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> TimelineClip? {
        guard let (timeline, clip, others) = placementContext(id, in: timelineID, layer: layerID),
              clip.loop == nil, let sourceDuration = sourceDuration(of: clip)
        else {
            return nil
        }
        let locked = isFrameLocked(clip)
        var highest = footageEnd(of: clip, sourceDuration: sourceDuration, sceneTracks: sceneTracks)
        if let nextStart = others.filter({ $0.startOffset >= clip.endOffset }).map(\.startOffset).min() {
            highest = CMTimeMinimum(highest, nextStart)
        }
        let lowest = CMTimeAdd(clip.startOffset, minimumDuration(of: clip, in: timeline))
        let lower = timeline.placementTime(lowest, .up, frameLocked: locked)
        let upper = timeline.placementTime(highest, .down, frameLocked: locked)
        guard upper >= lower else { return nil }

        let proposedEnd = clip.timelineTime(forSourceTime: proposedTrimEnd)
        let end = timeline.placementTime(proposedEnd, .nearest, frameLocked: locked)
        let newEnd = CMTimeMinimum(CMTimeMaximum(end, lower), upper)
        var trimmed = clip
        trimmed.setTrailingEdge(at: newEnd)
        return trimmed
    }

    /// How far `clip`'s footage can slip (in its source time) and still
    /// give the joints at its ends the spare footage they play: before a
    /// cut it comes in at, the joint's lead from before its in point; after
    /// a cut it goes out at, the rest of that joint from after its out
    /// point. A slip took only the file's ends into account, and could
    /// leave a joint dissolving into what is below the layer with the
    /// outgoing sound stopping partway through its fade (F102). Nil where
    /// there is no joint, or the footage is a still or runs on, with no end.
    ///
    /// Given the `footage` a joint may play of the clip (its scenes,
    /// `jointFootage`), a joined clip keeps to it both ways, so a slip
    /// can't bring another shot into the transition.
    func jointSlipLimits(
        of clip: TimelineClip, among clips: [TimelineClip], sourceDuration: CMTime, within footage: CMTimeRange? = nil
    ) -> (lowest: CMTime?, highest: CMTime?) {
        guard !isStill(clip), sourceFold(of: clip) == nil else { return (nil, nil) }
        var lowest: CMTime?, highest: CMTime?
        // The joints' lengths are timeline time; a retimed clip plays more
        // or less source in them (`sourceSpan`). Backwards, the footage
        // before its start is past its trim's end in the file, and the
        // footage after its end before its trim's start.
        let reversed = clip.isReversed
        let first = footage?.start ?? .zero
        let last = footage?.end ?? sourceDuration
        if let lead = joinedLead(of: clip, among: clips) {
            let needed = clip.sourceSpan(lead, beforeStart: true)
            if reversed {
                highest = CMTimeSubtract(CMTimeSubtract(last, needed), clip.trimEnd)
            } else {
                lowest = CMTimeSubtract(CMTimeAdd(first, needed), clip.trimStart)
            }
        }
        if let next = successor(joining: clip, among: clips), let transition = next.transitionIn,
           let nextLead = joinedLead(of: next, among: clips) {
            let after = CMTimeMaximum(.zero, CMTimeSubtract(transition.duration, nextLead))
            let needed = clip.sourceSpan(after, beforeStart: false)
            if reversed {
                lowest = CMTimeSubtract(CMTimeAdd(first, needed), clip.trimStart)
            } else {
                highest = CMTimeSubtract(CMTimeSubtract(last, needed), clip.trimEnd)
            }
        }
        if footage != nil, lowest != nil || highest != nil {
            lowest = lowest ?? CMTimeSubtract(first, clip.trimStart)
            highest = highest ?? CMTimeSubtract(last, clip.trimEnd)
        }
        return (lowest, highest)
    }

    /// Where `clip`'s footage runs out past its leading edge (`atStart`) or
    /// its trailing edge, on the timeline and on its frames, as the trims
    /// bound it: the start or end of its file, or of the scene it plays
    /// given the assets' scores. Nil for a source with no footage to run
    /// out of there (shapes, text, an adjustment or a still), or an
    /// unknown clip. A trim drag shows its edge red once it is there.
    func footageLimit(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, atStart: Bool,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> CMTime? {
        guard let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID) else { return nil }
        let locked = isFrameLocked(clip)
        if atStart {
            return footageStart(of: clip, sceneTracks: sceneTracks).map { timeline.placementTime($0, .up, frameLocked: locked) }
        }
        guard !hasEndlessSource(clip), let sourceDuration = sourceDuration(of: clip) else { return nil }
        let end = footageEnd(of: clip, sourceDuration: sourceDuration, sceneTracks: sceneTracks)
        return timeline.placementTime(end, .down, frameLocked: locked)
    }

    /// Where the start of `clip`'s footage would play, on the timeline:
    /// its source's own start, or its scene's; nil for a source with no
    /// start. (Backwards, the leading edge is the end of the trim.)
    private func footageStart(of clip: TimelineClip, sceneTracks: [UUID: ChangeScoreTrack]?) -> CMTime? {
        var lowest: CMTime?
        if !hasEndlessSource(clip) {
            lowest = clip.timelineTime(forSourceTime: clip.isReversed ? (sourceDuration(of: clip) ?? clip.trimEnd) : .zero)
        }
        if let footage = trimFootage(of: clip, sceneTracks: sceneTracks) {
            let scene = clip.timelineTime(forSourceTime: clip.isReversed ? footage.end : footage.start)
            lowest = lowest.map { CMTimeMaximum($0, scene) } ?? scene
        }
        return lowest
    }

    /// Where the end of `clip`'s footage would play, on the timeline: its
    /// source's end, or its scene's.
    private func footageEnd(of clip: TimelineClip, sourceDuration: CMTime, sceneTracks: [UUID: ChangeScoreTrack]?) -> CMTime {
        var highest = clip.timelineTime(forSourceTime: !clip.isReversed ? sourceDuration : hasEndlessSource(clip) ? CMTimeSubtract(.zero, sourceDuration) : .zero)
        if let footage = trimFootage(of: clip, sceneTracks: sceneTracks) {
            highest = CMTimeMinimum(highest, clip.timelineTime(forSourceTime: clip.isReversed ? footage.start : footage.end))
        }
        return highest
    }

    /// The footage a trim of the clip's picture keeps to: from the start of
    /// the scene its first frame is in to the end of the scene its last
    /// frame is in, so an edge stops at a cut rather than running on into
    /// the next shot. Nil without `sceneTracks` (the scores by asset), and
    /// for sound taken off on its own, which has no picture edge to keep
    /// to. An asset whose scores aren't in yet is still held to the cuts
    /// made by hand.
    func trimFootage(of clip: TimelineClip, sceneTracks: [UUID: ChangeScoreTrack]?) -> CMTimeRange? {
        guard let sceneTracks, clip.streams != .audio, case .media(let id) = clip.source, sourceFold(of: clip) == nil else { return nil }
        return sceneFootage(of: clip, track: sceneTracks[id])
    }

    /// The clip after slipping its footage by `proposedDelta` (positive plays
    /// later footage): its start and end stay where they are and the part
    /// of the source it plays moves. Where the file runs out the footage
    /// stops at the file's start or end and the clip gets shorter from its
    /// end instead, down to the minimum length; `slipClip` then moves the
    /// clips after it in by as much. Video slips by whole frames. A joint at
    /// either end keeps the spare footage it plays (`jointSlipLimits`),
    /// given the assets' scores within the clip's scenes.
    /// A looped clip slips every iteration (`slippedLoop`).
    func resolvedSlip(
        of id: UUID, in timelineID: UUID, layer layerID: UUID, by proposedDelta: CMTime,
        sceneTracks: [UUID: ChangeScoreTrack]? = nil
    ) -> TimelineClip? {
        guard let (timeline, clip, _) = placementContext(id, in: timelineID, layer: layerID),
              let sourceDuration = sourceDuration(of: clip)
        else {
            return nil
        }
        if clip.loop != nil { return slippedLoop(clip, in: timeline, by: proposedDelta) }
        let locked = isFrameLocked(clip)
        // The drag is in timeline time; a retimed clip's footage moves by
        // more or less than that.
        var delta = clip.sourceDelta(forPlacedDelta: locked ? timeline.frameAligned(proposedDelta, .nearest) : proposedDelta)
        let limits = jointSlipLimits(
            of: clip, among: timeline.layer(id: layerID)?.clips ?? [], sourceDuration: sourceDuration,
            within: jointFootage(of: clip, frame: timeline.frameDuration, sceneTracks: sceneTracks)
        )
        // Only a slip that would take footage a joint plays is held back,
        // never one that gives it more.
        if let lowest = limits.lowest, delta < .zero { delta = CMTimeMaximum(delta, CMTimeMinimum(lowest, .zero)) }
        if let highest = limits.highest, delta > .zero { delta = CMTimeMinimum(delta, CMTimeMaximum(highest, .zero)) }
        let minimum = clip.isRetimed ? clip.sourceDuration(forPlaced: minimumDuration(of: clip, in: timeline)) : minimumDuration(of: clip, in: timeline)
        var start = CMTimeAdd(clip.trimStart, delta)
        var end = CMTimeAdd(clip.trimEnd, delta)
        // One that runs on has footage however far it slips.
        if sourceFold(of: clip) != nil {
            var slipped = clip
            slipped.trimStart = start
            slipped.trimEnd = end
            return clip.isRetimed ? coveringWholeFrames(slipped, in: timeline) : slipped
        }
        if start < .zero { start = .zero }
        if end > sourceDuration { end = sourceDuration }
        // Out of footage on both sides at once only when the slip runs
        // past the minimum length: keep the minimum against the file edge.
        if CMTimeSubtract(end, start) < minimum {
            if delta > .zero {
                start = CMTimeMaximum(.zero, CMTimeSubtract(sourceDuration, minimum))
                end = CMTimeAdd(start, minimum)
            } else {
                start = .zero
                end = CMTimeMinimum(sourceDuration, minimum)
            }
        }
        // A shortened clip stays a whole number of frames, kept against the
        // file edge it ran into.
        var length = CMTimeSubtract(end, start)
        if locked, !clip.isRetimed, length != clip.trimmedDuration {
            length = CMTimeMaximum(minimum, timeline.frameAligned(length, .down))
            if start == .zero { end = CMTimeAdd(start, length) } else { start = CMTimeSubtract(end, length) }
        }
        var slipped = clip
        slipped.trimStart = start
        slipped.trimEnd = end
        // A retimed clip shortened by the file's end, or a ramp, which
        // plays other footage for another length, still ends on a frame.
        return clip.isRetimed ? coveringWholeFrames(slipped, in: timeline) : slipped
    }

    /// The length of a source with no footage to run out of (a still, an
    /// adjustment or shapes, or a source that runs on): as long as anyone would want.
    static let unboundedLength = CMTime(value: 36_000, timescale: 1)

    /// Whether the clip's source has no footage to run out of, so its trim
    /// can reach past either end of it.
    func hasEndlessSource(_ clip: TimelineClip) -> Bool {
        sourceDuration(of: clip) == Self.unboundedLength
    }

    func sourceDuration(for source: ClipSource) -> CMTime? {
        switch resolvedInfo(for: source) {
        case .media(let clip) where clip.kind == .image: Self.unboundedLength
        case .media(let clip): clip.sourceEnd
        case .timeline(let timeline): timeline.duration
        case .adjustment, .graphic: Self.unboundedLength
        case nil: nil
        }
    }
}

/// A clip moving right to make room for one dragged in front of it.
struct PushedClip: Equatable {
    var from: CMTime
    var to: CMTime
}

/// How a clip move resolves: where the clip starts, and how far the clips
/// on its new layer starting at or after `pushFrom` move right for it.
struct ClipMove: Equatable {
    var start: CMTime
    var pushFrom: CMTime
    var push: CMTime
}

extension [TimelineClip] {
    /// Moves every clip that starts at or after `move.pushFrom` right by
    /// `move.push`, to make room for what `move` places.
    mutating func makeRoom(for move: ClipMove) {
        guard move.push > .zero else { return }
        for index in indices where self[index].startOffset >= move.pushFrom {
            self[index].startOffset = CMTimeAdd(self[index].startOffset, move.push)
        }
    }
}
