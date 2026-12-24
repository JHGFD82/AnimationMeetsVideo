import CoreMedia
import Foundation

// Timeline clips follow the scenes they were cut from: splitting a scene
// in the browser splits the clips that play across the new cut, and
// merging scenes joins clips that meet at the cut taken away. See
// docs/scene-cuts.md, "Clips follow their scenes".

/// The cuts an edit of an asset's scenes added and took away, in the
/// asset's original time.
struct SceneCutChange: Equatable {
    var added: [CMTime] = []
    var removed: [CMTime] = []

    var isEmpty: Bool { added.isEmpty && removed.isEmpty }

    /// The scene starts in `new` but not `old` are added cuts, and those in
    /// `old` but not `new` removed ones. The start of a stretch of footage
    /// is a scene start in both, so it is never taken for a cut.
    init(from old: [SceneRange], to new: [SceneRange]) {
        let before = old.map(\.start), after = new.map(\.start)
        added = after.filter { time in !before.contains { CMTimeCompare($0, time) == 0 } }
        removed = before.filter { time in !after.contains { CMTimeCompare($0, time) == 0 } }
    }

    init(added: [CMTime] = [], removed: [CMTime] = []) {
        self.added = added
        self.removed = removed
    }
}

/// Where a timeline clip is.
struct ClipLocation: Hashable {
    var timelineID: UUID
    var layerID: UUID
    var clipID: UUID
}

/// What following a scene edit did to the timelines.
struct SceneFollowResult: Equatable {
    /// Clips split in two (or more) at the new cuts.
    var split: [ClipLocation] = []
    /// Clips whose animation ran across a new cut, put into a timeline of
    /// their own and split there; the clip keeps its place and its
    /// animation, and now plays that timeline.
    var embedded: [ClipLocation] = []
    /// Pairs of clips joined into one where a cut was taken away.
    var joined: Int = 0
    /// Pairs of clips that met at a cut taken away but stayed two: a
    /// transition between them, different effects, speeds or settings.
    var keptApart: Int = 0
}

extension EditingProject {
    /// Changes an asset's scene edits and brings the timelines along (see
    /// `followSceneCuts(_:ofAsset:)`), as one edit.
    @discardableResult
    mutating func editScenesFollowingClips(
        ofAsset assetID: UUID, track: ChangeScoreTrack?, _ change: (inout SceneEdits) -> Void
    ) -> SceneFollowResult {
        let before = scenes(ofAsset: assetID, track: track)
        editScenes(ofAsset: assetID, change)
        let after = scenes(ofAsset: assetID, track: track)
        return followSceneCuts(SceneCutChange(from: before, to: after), ofAsset: assetID)
    }

    /// The cuts an edit would add and take away, without making it.
    func sceneCutChange(ofAsset assetID: UUID, track: ChangeScoreTrack?, applying change: (inout SceneEdits) -> Void) -> SceneCutChange {
        var copy = self
        let before = copy.scenes(ofAsset: assetID, track: track)
        copy.editScenes(ofAsset: assetID, change)
        return SceneCutChange(from: before, to: copy.scenes(ofAsset: assetID, track: track))
    }

    /// Whether any clip showing the asset's picture has keyframes at all,
    /// so that a new cut might embed one. Cheap, unlike finding the cuts.
    func hasAnimatedClips(ofAsset assetID: UUID) -> Bool {
        timelines.contains { timeline in
            timeline.layers.contains { layer in
                layer.clips.contains { follows($0, assetID) && !$0.animatedRanges.isEmpty }
            }
        }
    }

    /// The clips of the asset whose keyframes run across one of `cuts`, so
    /// that following them would put the clip into a timeline of its own
    /// rather than split it; see `followSceneCuts(_:ofAsset:)`.
    func clipsAnimated(across cuts: [CMTime], ofAsset assetID: UUID) -> [ClipLocation] {
        var found: [ClipLocation] = []
        for timeline in timelines {
            for layer in timeline.layers {
                for clip in layer.clips where follows(clip, assetID) {
                    if cuts.contains(where: { clip.plays($0) && clip.isAnimated(across: $0) }) {
                        found.append(ClipLocation(timelineID: timeline.id, layerID: layer.id, clipID: clip.id))
                    }
                }
            }
        }
        return found
    }

    /// Brings the clips cut from an asset in line with a change to its
    /// cuts, in every timeline. Only clips that show the asset's picture
    /// follow (sound taken off on its own is left whole).
    ///
    /// - A clip that plays across an added cut is split there, as the
    ///   blade splits it: nothing about how it plays changes. If any of its
    ///   keyframes are on both sides of the cut, it is instead put into a
    ///   new timeline, split there, and the clip plays that timeline with
    ///   all its effects and keyframes, which stay one animation.
    /// - Two clips that meet at a removed cut, the first ending where the
    ///   second starts in the footage and on the layer, are joined into
    ///   one. Their keyframes are joined; where a value differs on the two
    ///   sides, the first holds its value up to its last frame and the
    ///   second's value starts at the cut, so the joined clip plays as the
    ///   two did. Clips with a transition between them, or different
    ///   effects, speeds or settings, stay apart.
    @discardableResult
    mutating func followSceneCuts(_ change: SceneCutChange, ofAsset assetID: UUID) -> SceneFollowResult {
        var result = SceneFollowResult()
        guard !change.isEmpty else { return result }
        let frame = mediaClip(id: assetID).map(Self.sourceFrame(of:)) ?? CMTime(value: 1, timescale: 30)
        let removed = change.removed.sorted { CMTimeCompare($0, $1) < 0 }
        let added = change.added.sorted { CMTimeCompare($0, $1) < 0 }
        var newTimelines: [Timeline] = []
        for t in timelines.indices {
            for l in timelines[t].layers.indices {
                for cut in removed {
                    join(atCut: cut, ofAsset: assetID, timeline: t, layer: l, frame: frame, into: &result)
                }
                guard !added.isEmpty else { continue }
                let host = timelines[t]
                let layer = host.layers[l]
                var clips: [TimelineClip] = []
                for clip in layer.clips {
                    let cuts = follows(clip, assetID) ? added.filter(clip.plays) : []
                    guard !cuts.isEmpty else {
                        clips.append(clip)
                        continue
                    }
                    let location = ClipLocation(timelineID: host.id, layerID: layer.id, clipID: clip.id)
                    if cuts.contains(where: clip.isAnimated(across:)) {
                        let name = "\(mediaClip(id: assetID)?.name ?? "Clip") Scenes"
                        let (outer, nested) = Self.embedding(clip, splitAt: cuts, named: name, kind: layer.kind, like: host)
                        newTimelines.append(nested)
                        clips.append(outer)
                        result.embedded.append(location)
                    } else {
                        clips += clip.pieces(splitAt: cuts, on: host)
                        result.split.append(location)
                    }
                }
                timelines[t].layers[l].clips = clips
            }
        }
        timelines += newTimelines
        return result
    }

    /// Whether a clip follows the asset's scenes: it plays the asset's
    /// picture, straight through. A looped clip is left as it is, since a
    /// cut in what it repeats falls in every iteration.
    private func follows(_ clip: TimelineClip, _ assetID: UUID) -> Bool {
        guard case .media(let id) = clip.source, id == assetID else { return false }
        return clip.streams != .audio && clip.loop == nil
    }

    /// How long a frame of the asset lasts in its own time.
    private static func sourceFrame(of media: MediaClip) -> CMTime {
        let rate = media.frameRate > 0 ? media.frameRate : 30
        return CMTime(value: 1_000_000, timescale: Int32((rate * 1_000_000).rounded()))
    }

    // MARK: Splitting

    /// The clip put into a new timeline of its own, `like` the one it is
    /// in, split there at `cuts` with none of its effects, keyframes,
    /// speed or transitions: those stay on the clip, which keeps its ID and
    /// place and now plays the new timeline. Its keyframes move from the
    /// footage's time into the new timeline's, which starts where its trim
    /// did.
    static func embedding(
        _ clip: TimelineClip, splitAt cuts: [CMTime], named name: String, kind: LayerKind, like host: Timeline
    ) -> (outer: TimelineClip, nested: Timeline) {
        var inner = TimelineClip(source: clip.source, startOffset: .zero, trimStart: clip.trimStart, trimEnd: clip.trimEnd)
        inner.streams = clip.streams
        inner.soundMuted = clip.soundMuted
        inner.autoMatteEnabled = clip.autoMatteEnabled
        let nested = Timeline(
            name: name,
            layers: [TimelineLayer(customName: nil, kind: kind, clips: inner.pieces(splitAt: cuts, on: host))],
            frameSize: host.frameSize, frameRate: host.frameRate, colorSpace: host.colorSpace
        )
        var outer = clip
        outer.source = .timeline(nested.id)
        outer.trimStart = .zero
        outer.trimEnd = clip.trimmedDuration
        outer.streams = .videoAndAudio
        outer.soundMuted = false
        outer.autoMatteEnabled = false
        outer.shiftSourceTimes(by: CMTimeMultiply(clip.trimStart, multiplier: -1))
        return (outer, nested)
    }

    // MARK: Joining

    /// Joins the clips on one layer that meet at `cut`, where it was taken
    /// away; see `followSceneCuts(_:ofAsset:)`.
    private mutating func join(
        atCut cut: CMTime, ofAsset assetID: UUID, timeline t: Int, layer l: Int, frame: CMTime, into result: inout SceneFollowResult
    ) {
        var clips = timelines[t].layers[l].clips.sorted { $0.startOffset < $1.startOffset }
        var index = 0
        while index + 1 < clips.count {
            let first = clips[index], second = clips[index + 1]
            guard follows(first, assetID), follows(second, assetID),
                  Self.meet(first, second, at: cut, frame: timelines[t].frameDuration) else {
                index += 1
                continue
            }
            guard let joined = Self.joined(first, second, at: cut, frame: frame) else {
                result.keptApart += 1
                index += 1
                continue
            }
            clips.replaceSubrange(index...index + 1, with: [joined])
            result.joined += 1
        }
        // Keep the layer's own order where nothing was joined.
        if clips.count != timelines[t].layers[l].clips.count {
            timelines[t].layers[l].clips = clips
        }
    }

    /// Whether `second` carries on from `first` at `cut`: next to each
    /// other on the layer, and in the footage on either side of the cut.
    /// Split on the timeline's frames (`pieces(splitAt:on:)`), they meet at
    /// the moment playing at the first frame (`frame` long) after the cut.
    private static func meet(_ first: TimelineClip, _ second: TimelineClip, at cut: CMTime, frame: CMTime) -> Bool {
        guard first.isReversed == second.isReversed,
              CMTimeAbsoluteValue(CMTimeSubtract(second.startOffset, first.endOffset)) < Timeline.abutmentTolerance
        else { return false }
        let played = first.timelineTime(forSourceTime: cut)
        if first.isReversed {
            // Split backwards (`pieces(splitAt:on:)`): at the first frame
            // after the cut's time less a frame, so the cut plays within
            // the frame from there.
            guard CMTimeCompare(first.trimStart, second.trimEnd) == 0, CMTimeCompare(first.trimStart, cut) >= 0 else { return false }
            return CMTimeCompare(played, first.endOffset) >= 0 && CMTimeCompare(CMTimeSubtract(played, first.endOffset), frame) < 0
        }
        guard CMTimeCompare(first.trimEnd, second.trimStart) == 0, CMTimeCompare(first.trimEnd, cut) >= 0 else { return false }
        // The cut plays within the first's last frame (or at its end).
        return CMTimeCompare(played, first.endOffset) <= 0 && CMTimeCompare(CMTimeSubtract(first.endOffset, played), frame) < 0
    }

    /// The two clips as one, or nil when they differ in more than their
    /// keyframed values. `frame` is a frame of the footage, how long
    /// before the cut the first clip's value is held.
    static func joined(_ first: TimelineClip, _ second: TimelineClip, at cut: CMTime, frame: CMTime) -> TimelineClip? {
        guard first.transitionOut == nil, second.transitionIn == nil,
              first.streams == second.streams, first.enabled == second.enabled,
              first.soundMuted == second.soundMuted, first.autoMatteEnabled == second.autoMatteEnabled,
              first.passThrough == second.passThrough, first.page == second.page, first.afterItsEnd == second.afterItsEnd,
              first.loop == second.loop,
              first.reach == second.reach,
              first.time == second.time, first.shutter == second.shutter,
              first.followsMusic == second.followsMusic,
              sameShape(first.effects, second.effects), sameShape(first.audioEffects, second.audioEffects)
        else { return nil }
        var joined = first
        joined.transitionOut = second.transitionOut
        // Each half kept the whole clip's markers, so each gives those on
        // its own side of the cut, with what was changed on it since.
        let isReversed = first.isReversed
        let meeting = isReversed ? first.trimStart : first.trimEnd
        joined.markers = (first.markers.filter { ($0.time < meeting) != isReversed } + second.markers.filter { ($0.time < meeting) == isReversed })
            .sorted { $0.time < $1.time }
        if first.isReversed {
            // Backwards, keyframes can't be told apart by side of the cut
            // the way holds need, so only clips animated alike join.
            guard first.anchorPoint == second.anchorPoint, first.volume == second.volume, first.pan == second.pan,
                  first.effects == second.effects, first.audioEffects == second.audioEffects
            else { return nil }
            joined.trimStart = second.trimStart
            return joined
        }
        joined.trimEnd = second.trimEnd
        let hold = CMTimeMaximum(first.trimStart, CMTimeSubtract(cut, frame))
        func join<V>(_ a: AnimatedValue<V>, _ b: AnimatedValue<V>) -> AnimatedValue<V> {
            a.joined(with: b, at: cut, holdingFrom: hold)
        }
        joined.anchorPoint = join(first.anchorPoint, second.anchorPoint)
        joined.volume = join(first.volume, second.volume)
        joined.pan = join(first.pan, second.pan)
        joined.effects = zip(first.effects, second.effects).map { a, b in
            var effect = a
            effect.controls = zip(a.controls, b.controls).map { x, y in
                var control = x
                control.number = join(x.number, y.number)
                return control
            }
            return effect
        }
        joined.audioEffects = zip(first.audioEffects, second.audioEffects).map { a, b in
            var effect = a
            effect.controls = zip(a.controls, b.controls).map { x, y in
                var control = x
                control.number = join(x.number, y.number)
                return control
            }
            return effect
        }
        return joined
    }

    /// Whether two stacks hold the same effects and controls in the same
    /// order (as the two halves of a split clip do), whatever their values.
    private static func sameShape(_ a: [Effect], _ b: [Effect]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { x, y in
            x.id == y.id && x.kind == y.kind && x.controls.map(\.id) == y.controls.map(\.id)
        }
    }
}

extension TimelineClip {
    /// Whether the clip plays the moment `time` of its source, other than
    /// at its very first or last.
    func plays(_ time: CMTime) -> Bool {
        CMTimeCompare(trimStart, time) < 0 && CMTimeCompare(time, trimEnd) < 0
    }

    /// Whether any of the clip's keyframed values has keyframes on both
    /// sides of `time` in its source.
    func isAnimated(across time: CMTime) -> Bool {
        animatedRanges.contains { CMTimeCompare($0.lowerBound, time) < 0 && CMTimeCompare(time, $0.upperBound) < 0 }
    }

    /// The first to last keyframe of every keyframed value on the clip.
    var animatedRanges: [ClosedRange<CMTime>] {
        var ranges = [anchorPoint.animatedRange, volume.animatedRange, pan.animatedRange, time.speed.animatedRange]
        for effect in effects + audioEffects {
            ranges += effect.controls.map(\.number.animatedRange)
        }
        return ranges.compactMap { $0 }
    }

    /// Moves everything on the clip kept in its source time by `delta`:
    /// every keyframe (text styles and variations among them), its markers,
    /// the spans and bases its Keyframing effects write to, and the frame
    /// it is tied to the music by. Driven keyframes that hadn't been edited by hand
    /// still count as not edited once moved.
    mutating func shiftSourceTimes(by delta: CMTime) {
        moveSourceTimes { CMTimeAdd($0, delta) }
        time.speed = time.speed.shifted(by: delta)
    }

    /// Moves everything `shiftSourceTimes` does, but the speed, to where
    /// `move` puts its time.
    mutating func moveSourceTimes(_ move: (CMTime) -> CMTime) {
        let untouched = Set(effects.compactMap { effect -> UUID? in
            guard let setup = effect.keyframing, let target = setup.target, let number = number(of: target),
                  setup.writtenPrint == EditingProject.fingerprint(of: number)
            else { return nil }
            return effect.id
        })
        anchorPoint = anchorPoint.movingTimes(move)
        volume = volume.movingTimes(move)
        pan = pan.movingTimes(move)
        for e in effects.indices {
            effects[e].moveSourceTimes(move)
        }
        for e in audioEffects.indices {
            audioEffects[e].moveSourceTimes(move)
        }
        if let frame = music?.frame { music?.frame = move(frame) }
        for m in markers.indices { markers[m].time = move(markers[m].time) }
        for e in effects.indices where untouched.contains(effects[e].id) {
            if let target = effects[e].keyframing?.target, let number = number(of: target) {
                effects[e].keyframing?.writtenPrint = EditingProject.fingerprint(of: number)
            }
        }
    }

    /// The clip split at each of `cuts` it plays, as the blade splits it.
    func pieces(splitAt cuts: [CMTime], on timeline: Timeline) -> [TimelineClip] {
        var pieces = [self]
        for cut in cuts.sorted(by: { CMTimeCompare($0, $1) < 0 }) {
            guard let piece = pieces.first(where: { $0.plays(cut) }) else { continue }
            // On the timeline's frames, as the blade splits: at the first
            // frame whose picture (`shownSourceTime`) is the second half's
            // scene, the new one forwards, the earlier one backwards. Where
            // the source's rate differs from the timeline's, the cut plays
            // between two frames, and a half starting there was trimmed to
            // whole frames on reopening, leaving a frame of nothing. Both
            // halves meet at the clip's edge mapping there, so each keeps
            // the whole clip's mapping and every frame shows and reads what
            // it did; a source frame by the cut may be passed over, as the
            // whole clip passed over it.
            //
            // Forwards the frame at `t` shows the cut's side from the cut's
            // own time on; backwards a frame shows the source below its
            // edge time, so it shows the earlier side once its next frame's
            // edge time is past the cut: from the first frame after the
            // cut's time less a frame. With matching rates both are the
            // cut's own time, where they always split.
            let frameLength = timeline.frameDuration
            let played = piece.timelineTime(forSourceTime: cut)
            let frame = piece.isReversed
                ? CMTimeAdd(timeline.frameAligned(CMTimeSubtract(played, frameLength), .down), frameLength)
                : timeline.frameAligned(played, .up)
            let split = piece.sourceTime(atTimelineTime: frame)
            guard frame > piece.startOffset, frame < piece.endOffset, piece.plays(split) || split == cut,
                  CMTimeCompare(split, cut) >= 0
            else { continue }
            pieces.splitClip(piece.id, at: split, startingSecondAt: frame)
        }
        return pieces
    }
}

extension AnimatedValue {
    /// This value, which applies up to `cut` in the source, followed by
    /// `next`, which applies from it. Alike, it stays as it is. Otherwise
    /// this one's keyframes before `hold` are kept with a hold keyframe at
    /// `hold` (the last frame before the cut) holding its value, and
    /// `next`'s keyframes after the cut with one at the cut taking its
    /// value there; where the two values meet at the cut, no hold is
    /// needed.
    func joined(with next: AnimatedValue, at cut: CMTime, holdingFrom hold: CMTime) -> AnimatedValue {
        guard self != next else { return self }
        let mine = value(at: hold), theirs = next.value(at: cut)
        var frames = keyframes.filter { CMTimeCompare($0.time, hold) < 0 }
        if mine != theirs {
            var held = keyframe(at: hold) ?? Keyframe(time: hold, value: mine)
            held.value = mine
            held.hold = true
            held.easeOut = nil
            frames.append(held)
        } else {
            // One value across the cut: this side's own keyframes up to it.
            frames += keyframes.filter { CMTimeCompare($0.time, hold) >= 0 && CMTimeCompare($0.time, cut) < 0 }
        }
        var start = next.keyframe(at: cut) ?? Keyframe(time: cut, value: theirs)
        start.value = theirs
        frames.append(start)
        frames += next.keyframes.filter { CMTimeCompare($0.time, cut) > 0 }
        return AnimatedValue(value, keyframes: frames)
    }
}

extension Effect {
    /// Moves everything on the effect kept in its clip's source time by
    /// `delta`; see `TimelineClip.shiftSourceTimes(by:)`.
    mutating func shiftSourceTimes(by delta: CMTime) {
        moveSourceTimes { CMTimeAdd($0, delta) }
    }

    /// The same, to where `move` puts each time.
    mutating func moveSourceTimes(_ move: (CMTime) -> CMTime) {
        for c in controls.indices {
            controls[c].number = controls[c].number.movingTimes(move)
        }
        if text != nil {
            for v in text!.variations.indices {
                text!.variations[v].value = text!.variations[v].value.movingTimes(move)
            }
            for r in text!.runs.indices {
                for path in TextRunStyle.numbers {
                    text!.runs[r].style[keyPath: path] = text!.runs[r].style[keyPath: path]?.movingTimes(move)
                }
                for path in TextRunStyle.colors {
                    text!.runs[r].style[keyPath: path] = text!.runs[r].style[keyPath: path]?.movingTimes(move)
                }
            }
        }
        if keyframing != nil {
            keyframing!.range = keyframing!.range.map { CMTimeRange(start: move($0.start), end: move($0.end)) }
            keyframing!.base = keyframing!.base?.movingTimes(move)
        }
    }
}
