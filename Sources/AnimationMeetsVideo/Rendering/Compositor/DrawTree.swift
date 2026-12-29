import CoreGraphics
import CoreMedia
import Foundation

/// A timeline as the compositor draws it: layers' clips from the top down,
/// where a nested timeline is a group holding the clips of its own layers
/// (see docs/effects.md, "How a clip is drawn"). Built with the
/// composition and not changed afterwards, so frames can be drawn from any
/// thread.
struct DrawClip: @unchecked Sendable {
    enum Content: @unchecked Sendable {
        case media(MediaDraw)
        case group(GroupDraw)
        case adjustment(AdjustmentDraw)
        /// A shape clip: transparency, which its stack draws shapes on.
        case graphic
        /// The clips of a masked layer, with what cuts them. It has no
        /// stack of its own.
        case masked(MaskedDraw)
    }

    var content: Content
    var stack: ClipStack
    /// The root times it draws in.
    var range: CMTimeRange
    /// The clip of the root timeline it belongs to, for naming the clips a
    /// rendered stretch takes part in.
    var owner: UUID
    /// The layer of its timeline it is on, which an adjustment layer's
    /// reach is made of.
    var layerID = UUID()
    /// The pictures its effects take, by the ID of the effect.
    var inputs: [UUID: InputDraw] = [:]
}

/// A picture an effect takes besides the clip's.
enum InputDraw: @unchecked Sendable {
    /// Footage on a composition track, with the transform that orients it
    /// and fits it into the frame of the timeline the clip is in.
    case track(TrackCopy, base: CGAffineTransform)
    /// A nested timeline, drawn as one picture.
    case group(GroupDraw)

    /// The tracks it reads.
    var trackIDs: [CMPersistentTrackID] {
        switch self {
        case .track(let copy, _): [copy.trackID]
        case .group(let group): group.children.flatMap(\.allTrackIDs)
        }
    }
}

/// An adjustment clip: no picture of its own, but a stack applied to the
/// layers it reaches (see docs/effects.md, "Adjustment layers").
struct AdjustmentDraw: @unchecked Sendable {
    /// The layers below it, in its timeline, that it reaches: all of them
    /// down to its reach, or none when the layer it reaches down to is above
    /// it.
    var reachedLayerIDs: Set<UUID>
    /// Whether it reaches every layer below it, whichever they are.
    var reachesAll: Bool
    /// The clips of those layers drawn while it plays, top first. Filled in
    /// by `DrawClip.assembled` as the tree is cut down to a stretch.
    var reached: [DrawClip] = []
}

/// The clips of a layer masked by another (see docs/layer-masks.md): drawn
/// over what is below as if there were no mask, then mixed with what was
/// below by the mask.
struct MaskedDraw: @unchecked Sendable {
    /// The layer's clips, top first.
    var clips: [DrawClip]
    /// The mask layer's, top first, drawn alone over nothing.
    var mask: [DrawClip]
    var mode: MatteMode
    /// The same for every layer the mask cuts, for them to share its
    /// picture; not known outside one build.
    var maskID: UUID
    /// Whether it cuts more than one layer.
    var isShared = false
    /// The clips the layer's adjustment clips took, top first: what is
    /// below, where the mask leaves them out, as they are unadjusted.
    /// Filled in by `DrawClip.assembled`.
    var under: [DrawClip] = []
}

extension MaskedDraw {
    /// The clips `Drawing.drawMasked` draws for it, and whether each time
    /// is over nothing. `overNothing` is whether the layer itself is.
    func drawn(overNothing: Bool) -> [(clips: [DrawClip], overNothing: Bool)] {
        [(under, overNothing), (clips, overNothing), (mask, true)].filter { !$0.clips.isEmpty }
    }
}

/// Another composition track holding the same footage, put earlier or later
/// than the clip's own: the frame after the current one for frame blending,
/// or earlier frames for echo and trails.
struct TrackCopy: Equatable, Sendable {
    var trackID: CMPersistentTrackID
    /// The root times it has frames for.
    var range: CMTimeRange
    /// How strong it is next to the clip's own picture.
    var strength: Double
    /// How much later in time its footage plays than the clip's own, so a
    /// moment of it is how the clip was that long before. In the time of
    /// the clip's timeline (`ClipStack.moment`).
    var delay = CMTime.zero
    /// For an effect's input, the file and which of its times play when,
    /// which the render key reads (a copy of the clip's own footage is
    /// keyed by the clip).
    var source: InputSource?
    /// For an effect's input, the colors its file's frames are in (a copy
    /// of the clip's own footage is in the clip's, `MediaDraw.colors`).
    var colors: SourceColors?
}

/// The footage an effect's input shows: a file, and the stretches of it
/// played at root times.
struct InputSource: Equatable, Sendable {
    struct Piece: Equatable, Sendable {
        var file: CMTimeRange
        var at: CMTime
        /// How long it plays in root time.
        var duration: CMTime
    }

    var url: URL
    var pieces: [Piece]
}

/// The frame of video a freeze frame's still is, for the matte of it a
/// Subject Mask cuts to.
struct FrozenDraw: Sendable {
    /// The video's file, as the project names it.
    var url: URL
    /// The file's frame, as mattes are numbered.
    var frame: Int
    /// What orients the video's frames and fits them into the frame of the
    /// timeline: mattes are as the file's frames are, the still upright.
    var base: CGAffineTransform
}

/// A picture read from a composition track, or a still, which has none.
struct MediaDraw: @unchecked Sendable {
    /// Invalid for a still.
    var trackID: CMPersistentTrackID
    /// Orients the track's frames and fits them into the frame of the
    /// timeline the clip is in (pixels, origin top left).
    var base: CGAffineTransform
    /// The clip's file as the project names it, even when it is read
    /// through another (`MediaFile`): what is kept for it is kept by this.
    var url: URL
    /// The file time drawn at `segmentStart`.
    var sourceStart: CMTime
    /// The root time `sourceStart` plays at.
    var segmentStart: CMTime
    /// How long a frame of the file lasts, and how much later a moment is in
    /// the file than in the original, for finding where between two frames
    /// a retimed moment falls.
    var frameDuration = CMTime.zero
    var alignmentOffset = CMTime.zero
    /// For Blend: the footage a frame later, to mix with the current frame
    /// by how far between the two the moment is.
    var nextFrame: TrackCopy?
    /// Whether the mix with the next frame follows the motion between the
    /// two (Optical Flow) instead of fading (Blend). Drawn so only at full
    /// quality: the viewer blends while it plays.
    var opticalFlow = false
    /// The end of the clip's trim, in its source time: Blend and Optical
    /// Flow mix in no frame from there on, which is the next shot's. Slowed
    /// down, a clip's last frames fall between its last frame and the one
    /// after the trim, and at 50% its last showed half the next shot's
    /// first (F105). Nil for none.
    var trimEnd: CMTime?
    /// How the clip's source time falls in the file, when it runs on past
    /// the file's end.
    var fold: SourceFold?
    /// For Echo: earlier frames, nearest first, layered under the current one.
    var echoes: [TrackCopy] = []
    /// For Trails: the footage as it was at earlier moments, nearest first,
    /// for copies of the finished clip. A still's copies have no track.
    var trails: [TrackCopy] = []
    /// For Feedback and Slit-Scan: the footage at earlier moments, each by
    /// its delay, for the steps above them drawn then.
    var moments: [TrackCopy] = []
    /// For Flow Smear: the footage some frames ahead, to measure the
    /// motion to.
    var ahead: TrackCopy?
    /// The picture of a still, drawn in place of a track's frames at every
    /// moment (see docs/graphic-layers.md).
    var still: StillPicture?
    /// For a freeze frame's still, the frame of video it is.
    var frozen: FrozenDraw?
    /// The size of the track's frames before `base`, when they have no
    /// transparency; nil when they may, and for stills.
    var opaqueSize: CGSize?
    /// The colors the track's frames are in (`MediaTrackInfo.colors`),
    /// which each is converted from to its timeline's; nil when they
    /// aren't known, when frames are drawn as they are. A picture passes
    /// straight through only when they are its timeline's.
    var colors: SourceColors?
    /// The ProRes copies its frames are read from instead of `url`
    /// (`ViewerCopies`), by file name, for the render key: a render drawn
    /// from the original before its copy was made is drawn again.
    var copiesRead: [String] = []

    /// The file time, in seconds, that `sourceTime` of the clip shows.
    func fileSeconds(at sourceTime: CMTime) -> Double {
        (fold?.nearest(sourceTime) ?? sourceTime).seconds + alignmentOffset.seconds
    }

    /// Every track the picture may be read from.
    var trackIDs: [CMPersistentTrackID] {
        ([trackID] + [nextFrame, ahead].compactMap { $0 }.map(\.trackID) + echoes.map(\.trackID) + trails.map(\.trackID)
            + moments.map(\.trackID))
            .filter { $0 != kCMPersistentTrackID_Invalid }
    }

    /// The same, keeping only the copies that have frames throughout `range`.
    func covering(_ range: CMTimeRange) -> MediaDraw {
        var copy = self
        func covers(_ copy: TrackCopy) -> Bool { copy.range.start <= range.start && copy.range.end >= range.end }
        copy.nextFrame = nextFrame.flatMap { covers($0) ? $0 : nil }
        copy.echoes = echoes.filter(covers)
        copy.trails = trails.filter(covers)
        copy.moments = moments.filter(covers)
        copy.ahead = ahead.flatMap { covers($0) ? $0 : nil }
        return copy
    }
}

/// A nested timeline.
struct GroupDraw: @unchecked Sendable {
    /// The nested timeline's frame.
    var frameSize: CGSize
    /// Fits its frame into the frame of the timeline it is placed in.
    var toOuter: CGAffineTransform
    /// Whether its layers are drawn straight into that timeline instead of
    /// as one picture.
    var passThrough: Bool
    /// Its layers' clips, top first.
    var children: [DrawClip]
    /// Whether the group's move may be applied to each layer inside, which
    /// is the same picture only while every step inside works on single
    /// pixels. An effect that depends on pixel size stops it.
    var pushesTransforms = true
    /// What makes it a pattern: its layers' clips are drawn in every
    /// instance (`Drawing.patternPicture`), and `toOuter` isn't used.
    @Boxed var pattern: PatternPlan? = nil

    var isPattern: Bool { pattern != nil }
}

/// A value kept to one side, so that what holds it is no bigger for it:
/// drawing goes as deep as timelines are nested, on a small stack.
@propertyWrapper struct Boxed<Value: Sendable>: Sendable {
    private final class Box: Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }

    private var box: Box

    init(wrappedValue: Value) { box = Box(wrappedValue) }

    var wrappedValue: Value {
        get { box.value }
        set { box = Box(newValue) }
    }
}

extension AdjustmentDraw {
    /// The clips `Drawing.drawAdjustment` draws for it, as many times as it
    /// does, and whether each time is over nothing. `overNothing` is
    /// whether the adjustment itself is.
    func drawn(overNothing: Bool) -> [(clips: [DrawClip], overNothing: Bool)] {
        let with = (clips: reached, overNothing: overNothing)
        if reachesAll { return [with] }
        let past = DrawClip.limited(reached) { !reachedLayerIDs.contains($0) }
        if past.isEmpty { return overNothing ? [with] : [with, (reached, true)] }
        return [with, (past, overNothing), (DrawClip.limited(reached) { reachedLayerIDs.contains($0) }, true)]
    }
}

extension DrawClip {
    /// The clip as drawn throughout `range`, which must not straddle the
    /// start or end of anything in it: nil if it isn't drawn there, with
    /// groups cut down to the children that are.
    func pruned(to range: CMTimeRange) throws -> DrawClip? {
        guard self.range.start <= range.start, self.range.end >= range.end else { return nil }
        var copy = self
        // An input the stretch doesn't have throughout is left out, and
        // the step that takes it does nothing.
        copy.inputs = try inputs.compactMapValues { input -> InputDraw? in
            switch input {
            case .track(let track, let base):
                guard track.range.start <= range.start, track.range.end >= range.end else { return nil }
                return InputDraw.track(track, base: base)
            case .group(var group):
                group.children = try Self.assembled(group.children.compactMap { try $0.pruned(to: range) })
                return group.children.isEmpty ? nil : InputDraw.group(group)
            }
        }
        if case .media(let media) = content {
            copy.content = .media(media.covering(range))
            return copy
        }
        if case .masked(var masked) = content {
            masked.clips = try masked.clips.compactMap { try $0.pruned(to: range) }
            guard !masked.clips.isEmpty else { return nil }
            masked.mask = try Self.assembled(masked.mask.compactMap { try $0.pruned(to: range) })
            copy.content = .masked(masked)
            return copy
        }
        guard case .group(var group) = content else { return copy }
        group.children = try Self.assembled(group.children.compactMap { try $0.pruned(to: range) })
        guard !group.children.isEmpty else { return nil }
        copy.content = .group(group)
        return copy
    }

    /// The clips of one timeline (top first), cut down to a stretch, with
    /// each adjustment clip taking the clips of the layers it reaches. Those
    /// are drawn through it instead of on their own. Lower adjustments go
    /// first, so one reaching down to them gets them as they are adjusted.
    /// Throws when they hold one another deeper than can be drawn, before
    /// making it: even letting go of a deep enough one runs out of stack.
    static func assembled(_ clips: [DrawClip]) throws -> [DrawClip] {
        var below: [DrawClip] = []
        /// How many adjustments deep those on each layer go.
        var levels: [UUID: Int] = [:]
        /// Puts `clip` over those in `below`, an adjustment holding those
        /// it reaches, which are returned.
        func add(_ clip: DrawClip, over below: inout [DrawClip]) throws -> [DrawClip] {
            guard case .adjustment(var adjustment) = clip.content else {
                below.insert(clip, at: 0)
                return []
            }
            let reaches: (DrawClip) -> Bool = { adjustment.reachesAll || adjustment.reachedLayerIDs.contains($0.layerID) }
            adjustment.reached = below.filter(reaches)
            let level = 1 + (adjustment.reached.compactMap { levels[$0.layerID] }.max() ?? 0)
            guard level <= NestingLimit.deepestDrawing else { throw CompositionError.stackedTooDeep }
            levels[clip.layerID] = max(levels[clip.layerID] ?? 0, level)
            below.removeAll(where: reaches)
            var taken = clip
            taken.content = .adjustment(adjustment)
            below.insert(taken, at: 0)
            return adjustment.reached
        }
        for clip in clips.reversed() {
            guard case .masked(var masked) = clip.content else {
                _ = try add(clip, over: &below)
                continue
            }
            // A masked layer's adjustments take what they reach into the
            // mask with them, where it is drawn unadjusted too.
            var inside: [DrawClip] = [], left = below
            for own in masked.clips.reversed() {
                guard own.isAdjustment else {
                    inside.insert(own, at: 0)
                    continue
                }
                let reached = try add(own, over: &left)
                inside.insert(left.removeFirst(), at: 0)
                masked.under += reached
            }
            masked.clips = inside
            if !masked.under.isEmpty { levels[clip.layerID] = (levels[clip.layerID] ?? 0) + 1 }
            var gathered = clip
            gathered.content = .masked(masked)
            below = [gathered] + left
        }
        return below
    }

    /// What drawing `clips` draws, each clip counted every time it is:
    /// taken from `left`, until none is left. `overNothing` as in
    /// `AdjustmentDraw.drawn`. Adjustments stopping at different layers draw
    /// those below them up to three times, and so on down.
    static func countDrawn(_ clips: [DrawClip], overNothing: Bool, left: inout Int) {
        var overNothing = overNothing
        for clip in clips.reversed() where left > 0 {
            left -= 1
            switch clip.content {
            case .group(let group): countDrawn(group.children, overNothing: !group.passThrough, left: &left)
            case .adjustment(let adjustment):
                for part in adjustment.drawn(overNothing: overNothing) { countDrawn(part.clips, overNothing: part.overNothing, left: &left) }
            case .masked(let masked):
                for part in masked.drawn(overNothing: overNothing) { countDrawn(part.clips, overNothing: part.overNothing, left: &left) }
            case .media, .graphic: break
            }
            for case .group(let group) in clip.inputs.values { countDrawn(group.children, overNothing: true, left: &left) }
            overNothing = false
        }
    }

    /// Whether any of `clips` is inside more than `limit` groups and
    /// adjustments. Goes through a list, as recursion is what it guards.
    static func isDeep(_ clips: [DrawClip], past limit: Int) -> Bool {
        var waiting = clips.map { (clip: $0, level: 0) }
        while let (clip, level) = waiting.popLast() {
            guard level <= limit else { return true }
            let inside = switch clip.content {
            case .group(let group): group.children
            case .adjustment(let adjustment): adjustment.reached
            // `under` is in the adjustments among `clips` too.
            case .masked(let masked): masked.clips + masked.mask
            case .media, .graphic: [DrawClip]()
            }
            waiting += inside.map { ($0, level + 1) }
            for case .group(let group) in clip.inputs.values {
                waiting += group.children.map { ($0, level + 1) }
            }
        }
        return false
    }

    /// Of `clips` (one timeline's, top first, as `assembled` left them),
    /// those on layers `keeps` takes, and each adjustment among them with
    /// only the clips it took from such layers; one left with none is
    /// dropped. An adjustment reaching part of the way down takes a lower
    /// adjustment whole, with layers past its own reach: this splits what
    /// it reaches from what it doesn't (F168).
    static func limited(_ clips: [DrawClip], to keeps: (UUID) -> Bool) -> [DrawClip] {
        clips.compactMap { clip in
            if case .masked(var masked) = clip.content {
                masked.clips = limited(masked.clips, to: keeps)
                guard !masked.clips.isEmpty else { return nil }
                masked.under = limited(masked.under, to: keeps)
                var copy = clip
                copy.content = .masked(masked)
                return copy
            }
            guard case .adjustment(var adjustment) = clip.content else { return keeps(clip.layerID) ? clip : nil }
            adjustment.reached = limited(adjustment.reached, to: keeps)
            guard !adjustment.reached.isEmpty else { return nil }
            var copy = clip
            copy.content = .adjustment(adjustment)
            return copy
        }
    }

    /// Every picture drawn from a track in it, top first.
    var leaves: [(clip: DrawClip, media: MediaDraw)] {
        switch content {
        case .media(let media): [(self, media)]
        case .group(let group): group.children.flatMap(\.leaves)
        case .adjustment(let adjustment): adjustment.reached.flatMap(\.leaves)
        case .masked(let masked): (masked.clips + masked.mask).flatMap(\.leaves)
        case .graphic: []
        }
    }

    /// Every track the clip and what is inside it read from.
    var allTrackIDs: [CMPersistentTrackID] {
        let own = inputs.values.flatMap(\.trackIDs)
        switch content {
        case .media(let media): return media.trackIDs + own
        case .group(let group): return group.children.flatMap(\.allTrackIDs) + own
        case .adjustment(let adjustment): return adjustment.reached.flatMap(\.allTrackIDs) + own
        case .masked(let masked): return (masked.clips + masked.mask).flatMap(\.allTrackIDs)
        case .graphic: return own
        }
    }

    /// This clip and every clip inside it, a masked layer's mask's too.
    var everyClip: [DrawClip] {
        switch content {
        case .media, .graphic: [self]
        case .group(let group): [self] + group.children.flatMap(\.everyClip)
        case .adjustment(let adjustment): [self] + adjustment.reached.flatMap(\.everyClip)
        case .masked(let masked): (masked.clips + masked.mask).flatMap(\.everyClip)
        }
    }

    /// Whether a transition that `isMeant` goes between two clips of one
    /// layer anywhere in `clips` (one timeline's, top first).
    static func joinsPictures(_ clips: [DrawClip], where isMeant: (EdgeTransitions) -> Bool) -> Bool {
        for (clip, below) in zip(clips, clips.dropFirst())
        where clip.layerID == below.layerID && clip.stack.edges.map(isMeant) == true { return true }
        return clips.contains { clip in
            let inside = switch clip.content {
            case .media, .graphic: false
            case .group(let group): joinsPictures(group.children, where: isMeant)
            case .adjustment(let adjustment): joinsPictures(adjustment.reached, where: isMeant)
            case .masked(let masked): [masked.clips, masked.mask, masked.under].contains { joinsPictures($0, where: isMeant) }
            }
            return inside || clip.inputs.values.contains { if case .group(let group) = $0 { joinsPictures(group.children, where: isMeant) } else { false } }
        }
    }

    /// The clips of its layer it draws: itself, or a masked layer's.
    var layerClips: [DrawClip] {
        if case .masked(let masked) = content { masked.clips } else { [self] }
    }

    /// Whether a layer mask cuts it, or anything inside it.
    var hasLayerMask: Bool {
        switch content {
        case .masked: true
        case .media, .graphic: false
        case .group(let group): group.children.contains(where: \.hasLayerMask)
        case .adjustment(let adjustment): adjustment.reached.contains(where: \.hasLayerMask)
        }
    }

    /// The clips of the root timeline that take part in it, those of a
    /// masked layer and of its mask.
    var owners: Set<UUID> {
        guard case .masked(let masked) = content else { return [owner] }
        return Set((masked.clips + masked.mask).flatMap(\.owners))
    }

    /// Whether it is a pattern clip, or one is inside it.
    var hasPattern: Bool {
        everyClip.contains { if case .group(let group) = $0.content { group.isPattern } else { false } }
    }

    /// Whether it is an adjustment clip.
    var isAdjustment: Bool {
        if case .adjustment = content { true } else { false }
    }

    /// The root times in which anything in it changes from frame to frame.
    var animatedRanges: [CMTimeRange] {
        everyClip.flatMap { clip -> [CMTimeRange] in
            guard case .group(let group) = clip.content, let pattern = group.pattern else { return clip.stack.animatedRanges }
            return clip.stack.animatedRanges + pattern.animatedRanges
        }.merged()
    }

    var hasTransitions: Bool {
        everyClip.contains { $0.stack.hasTransitions }
    }
}

extension DrawClip {
    /// The same drawing with each clip's effects and anchor point as they
    /// are in `clips` (every clip of the project, by ID): what a drag of a
    /// value changes, and all it changes when the project's structure is
    /// the same (`EditingProject.structure`). The viewer redraws its paused
    /// frame from this rather than building the timeline again. Nil when a
    /// picture in it isn't drawn from a clip's own stack, as a render
    /// isn't, so it can't follow the edit.
    func withValues(from clips: [UUID: TimelineClip]) -> DrawClip? {
        if case .masked(var masked) = content {
            func patched(_ drawn: [DrawClip]) -> [DrawClip]? {
                let patched = drawn.compactMap { $0.withValues(from: clips) }
                return patched.count == drawn.count ? patched : nil
            }
            guard let own = patched(masked.clips), let mask = patched(masked.mask), let under = patched(masked.under) else { return nil }
            (masked.clips, masked.mask, masked.under) = (own, mask, under)
            var copy = self
            copy.content = .masked(masked)
            return copy
        }
        guard let id = stack.clipID else { return nil }
        var copy = self
        if let clip = clips[id] {
            copy.stack.effects = clip.effects
            copy.stack.anchorPoint = clip.anchorPoint
        }
        if let lattice = stack.lattice {
            guard let patched = lattice.withValues(from: clips, for: copy.stack.effects) else { return nil }
            copy.stack.lattice = patched
        }
        switch content {
        case .group(var group):
            var children: [DrawClip] = []
            for child in group.children {
                guard let patched = child.withValues(from: clips) else { return nil }
                children.append(patched)
            }
            group.children = children
            if let cell = group.pattern?.cell, let id = cell.clipID, let clip = clips[id] {
                group.pattern?.cell?.effects = clip.effects
            }
            copy.content = .group(group)
        case .adjustment(var adjustment):
            var reached: [DrawClip] = []
            for clip in adjustment.reached {
                guard let patched = clip.withValues(from: clips) else { return nil }
                reached.append(patched)
            }
            adjustment.reached = reached
            copy.content = .adjustment(adjustment)
        case .media, .graphic, .masked:
            break
        }
        for (effectID, input) in inputs {
            guard case .group(var group) = input else { continue }
            var children: [DrawClip] = []
            for child in group.children {
                guard let patched = child.withValues(from: clips) else { return nil }
                children.append(patched)
            }
            group.children = children
            copy.inputs[effectID] = .group(group)
        }
        return copy
    }
}

extension EditingProject {
    /// Every clip of every timeline, by ID, and for each pattern the one
    /// that holds its cell, by the pattern's.
    var clipsByID: [UUID: TimelineClip] {
        var clips: [UUID: TimelineClip] = [:]
        for timeline in timelines {
            if let cell = timeline.cellClip { clips[cell.id] = cell }
            for layer in timeline.layers {
                for clip in layer.clips { clips[clip.id] = clip }
            }
        }
        return clips
    }
}
