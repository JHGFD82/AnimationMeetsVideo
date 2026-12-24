import AVFoundation
import CoreMedia
import Foundation

// Resolving a timeline, nested timelines included, into the clips it
// draws and the media placed for them.
extension CompositionExporter {
    /// Resolves a timeline into the clips drawn in it, top layer first,
    /// with a nested timeline's clips inside its own, and collects the
    /// media that makes up the composition's tracks in `hosts`. `window` is
    /// the visible range in this timeline's own time, `offset` maps this
    /// timeline's time to root time, and `outerVolume` holds the volumes of
    /// the clips and layers this timeline is nested in (innermost first).
    /// Inside a retimed nested timeline, root time is that timeline's own,
    /// until `nest` and `settleNested` take it out to the root's.
    static func flatten(
        project: EditingProject,
        timelineID: UUID,
        visiting: Set<UUID>,
        nesting: NestingLimit,
        window: CMTimeRange,
        offset: CMTime,
        outerVolume: [MixStage],
        rootClipID: UUID?,
        silent: Bool = false,
        hosts: inout [TrackHost]
    ) async throws -> [BuildNode] {
        guard !visiting.contains(timelineID) else {
            throw CompositionError.cyclicTimeline
        }
        guard let timeline = project.timeline(id: timelineID) else { return [] }
        var visiting = visiting
        visiting.insert(timelineID)

        let center = CGPoint(x: timeline.frameSize.width / 2, y: timeline.frameSize.height / 2)
        var drawn: [UUID: [BuildNode]] = [:]
        // Main's music shown where Main is nested is heard through it.
        for layer in timeline.layers where layer.shared?.isHeard ?? true {
            // Sound and Music layers act as a fader and pan over their
            // clips' own; video layers have neither of their own.
            let layerVolume = layer.kind.isAudio ? [MixStage(id: layer.id, shift: offset)] : []
            let volume = layerVolume + outerVolume
            let clips = layer.clips.sorted(by: { $0.startOffset < $1.startOffset })
            let own = TrackHost(volume: volume)
            // The incoming clip's frames before a joined cut, on a track of
            // their own above the layer's, so they can overlap the outgoing
            // clip that is still playing there.
            let overlay = TrackHost()
            // Frames shown under a transition at a cut, on a track of their
            // own below the layer's so the two can overlap.
            let underlay = TrackHost()
            // The sound of every clip, each on a track of its own to be played
            // through its own volume, pan and effects. Giving a clip one of
            // those later then isn't a change to what the player is built
            // from, which would swap its item (and blink the viewer) as a
            // volume is dragged across 0 dB. A track costs about 0.1 ms of
            // decoding per second of sound.
            var clipSound: [TrackHost] = []
            // The footage again, for frame blending, echo and trails.
            var copyHosts: [TrackHost] = []
            var nestedHosts: [TrackHost] = []
            var overlayNodes: [BuildNode] = [], ownNodes: [BuildNode] = [], underlayNodes: [BuildNode] = []

            for clip in clips {
                // Media is loaded clip by clip; a build no longer wanted
                // stops between them.
                try Task.checkCancellation()
                func stack(of clip: TimelineClip, edges: EdgeTransitions? = nil) -> ClipStack {
                    var stack = ClipStack(
                        clip: clip, center: center, shift: offset, edges: edges, colorSpace: timeline.colorSpace, frameDuration: timeline.frameDuration
                    )
                    if timeline.isPattern, !clip.effects.isEmpty { 
                        let paths = timeline.pathClips(for: clip).map {
                            ClipStack(clip: $0, center: center, shift: .zero, frameDuration: timeline.frameDuration)
                        }
                        stack.lattice = PatternLattice(timeline, paths: paths)
                    }
                    // A Waveform hears its timeline's sound, read ahead.
                    if clip.effects.contains(where: { $0.kind == .waveform }) {
                        stack.sounds = project.waveformSounds(for: clip, in: timeline)
                        WaveformAudio.shared.prefetch(stack.sounds.values.flatMap(\.urls))
                    }
                    return stack
                }
                // The clip's volume counts in its source time, which a
                // retimed clip plays through at its speed; when that is
                // changing, on the pieces its sound plays in.
                let rate = abs(clip.speed(atSource: clip.trimStart)) / 100
                var clipVolume = MixStage(
                    id: clip.id,
                    shift: CMTimeAdd(offset, CMTimeSubtract(clip.startOffset, CMTimeMultiplyByFloat64(clip.trimStart, multiplier: 1 / rate))),
                    rate: rate
                )
                // Fades under its transitions and its neighbors', with the
                // sound past its ends that a crossfade at a cut plays.
                let audioFades = project.playsAudio(clip) ? project.audioFades(of: clip, among: clips) : ([], .zero, .zero)
                // A ramp's sound past its ends goes by the same map.
                clipVolume.timeMap = mixTimeMap(
                    of: clip, reach: (audioFades.head, audioFades.tail), window: window, offset: offset, frameDuration: timeline.frameDuration
                )
                let fadeStages = audioFades.fades.map { MixStage(id: clip.id, shift: offset, fade: $0.shifted(by: offset)) }
                let lead = project.joinedLead(of: clip, among: clips) ?? .zero
                var clipStack = stack(of: clip)
                if project.playsVideo(clip) {
                    clipStack.edges = EdgeTransitions(clip: clip, frameSize: timeline.frameSize, lead: lead)
                }
                // A nested timeline plays its own frames and sound past its
                // ends at a joined cut, drawn from one flattening of it; a
                // media clip's go on tracks of their own. It does so under
                // its neighbor's transition too, so this doesn't wait for
                // one of its own: a joining transition is the incoming
                // clip's, and the outgoing one has none.
                var reach = (head: lead, tail: CMTime.zero)
                var underReach = (head: CMTime.zero, tail: CMTime.zero)
                if case .timeline = clip.source {
                    underReach = jointUnderlay(of: clip, among: clips, project: project)
                    reach.head = CMTimeMaximum(CMTimeMaximum(lead, underReach.head), audioFades.head)
                    reach.tail = CMTimeMaximum(underReach.tail, audioFades.tail)
                }
                let placed = CMTimeRange(start: CMTimeSubtract(clip.startOffset, reach.head), end: CMTimeAdd(clip.endOffset, reach.tail))
                let visible = placed.intersection(window)
                guard visible.isValid, visible.duration > .zero else { continue }
                if visiting.count > 1 { try nesting.countClip() }
                let owner = rootClipID ?? clip.id

                // The pictures its effects take come from the browser, not
                // the timeline: footage on tracks of its own, or a nested
                // timeline drawn as one picture.
                var inputs: [UUID: BuildInput] = [:]
                for effect in clip.effects where effect.enabled && effect.kind.takesInput {
                    guard let input = effect.input else { continue }
                    switch input.source {
                    case .asset(let assetID):
                        if let (placement, base) = try await inputPlacement(
                            assetID, input: input, clip: clip, visible: visible,
                            project: project, frameSize: timeline.frameSize, offset: offset
                        ) {
                            copyHosts.append(TrackHost(placements: [placement]))
                            inputs[effect.id] = .track(placement, base: base)
                        }
                    case .timeline(let nestedID):
                        guard let nested = project.timeline(id: nestedID) else { continue }
                        guard !visiting.contains(nestedID) else { throw CompositionError.cyclicTimeline }
                        if nested.isPattern {
                            // As a clip of it would be, whole in the frame.
                            let start = CMTimeSubtract(clip.startOffset, input.offset)
                            let placed = TimelineClip(
                                source: .timeline(nestedID), startOffset: start, trimStart: .zero,
                                trimEnd: CMTimeSubtract(clip.endOffset, start), streams: .video
                            )
                            let (parts, inner) = try await flattenNested(
                                nested, clip: placed, project: project, visiting: visiting, nesting: nesting, visible: visible, offset: offset,
                                in: timeline, outer: [], owner: owner, silent: true
                            )
                            nestedHosts += inner
                            let children = parts.filter { !$0.children.isEmpty }.map { part in
                                BuildNode(
                                    content: .group(
                                        frameSize: nested.frameSize, toOuter: .identity, passThrough: false, children: part.children, pattern: part.pattern
                                    ),
                                    stack: stack(of: placed), range: CMTimeRange(start: CMTimeAdd(part.range.start, offset), duration: part.range.duration),
                                    owner: owner, layerID: layer.id
                                )
                            }
                            if !children.isEmpty {
                                inputs[effect.id] = .group(frameSize: timeline.frameSize, toOuter: .identity, children: children)
                            }
                            continue
                        }
                        var inner: [TrackHost] = []
                        let children = try await flatten(
                            project: project, timelineID: nestedID, visiting: visiting, nesting: nesting,
                            window: CMTimeRange(
                                start: CMTimeAdd(input.offset, CMTimeSubtract(visible.start, clip.startOffset)), duration: visible.duration
                            ),
                            offset: CMTimeAdd(offset, CMTimeSubtract(clip.startOffset, input.offset)),
                            outerVolume: [], rootClipID: owner, silent: true, hosts: &inner
                        )
                        nestedHosts += inner
                        if !children.isEmpty {
                            inputs[effect.id] = .group(
                                frameSize: nested.frameSize, toOuter: fitTransform(from: nested.frameSize, to: timeline.frameSize), children: children
                            )
                        }
                    }
                }

                /// `source`'s pictures from `sourceStart` placed at
                /// `placedStart` for `duration`, drawn through `stack`:
                /// footage on a track of `host`, or a still's picture.
                func spare(
                    _ source: TimelineClip, from sourceStart: CMTime, at placedStart: CMTime, for duration: CMTime,
                    stack: ClipStack, host: TrackHost
                ) async throws -> BuildNode? {
                    if let still = try await stillDraw(of: source, project: project, in: timeline) {
                        let shown = CMTimeRange(start: placedStart, duration: duration).intersection(window)
                        guard shown.isValid, shown.duration > .zero else { return nil }
                        return BuildNode(
                            content: .still(still.picture, url: still.url, base: still.base, frozen: still.frozen, trails: []), stack: stack,
                            range: CMTimeRange(start: CMTimeAdd(shown.start, offset), duration: shown.duration),
                            owner: owner, layerID: layer.id
                        )
                    }
                    // A retimed clip's footage past its ends plays on at its
                    // speed there, through its own time map (F165), which
                    // finds it without `sourceStart`.
                    let placed: (Placement, CGAffineTransform)?
                    if source.isRetimed {
                        placed = try await retimedPlacement(
                            of: source, over: CMTimeRange(start: placedStart, duration: duration),
                            project: project, frameSize: timeline.frameSize, frameDuration: timeline.frameDuration,
                            window: window, offset: offset, includesVideo: true, includesAudio: false
                        )
                    } else {
                        placed = try await mediaPlacement(
                            of: source, from: sourceStart, at: placedStart, for: duration,
                            project: project, frameSize: timeline.frameSize, frameDuration: timeline.frameDuration, window: window, offset: offset,
                            includesVideo: true, includesAudio: false
                        )
                    }
                    guard let (placement, base) = placed else { return nil }
                    host.placements.append(placement)
                    return BuildNode(content: .media(placement, base: base, extras: PlacementExtras()), stack: stack, range: .invalid, owner: owner, layerID: layer.id)
                }

                // Where this clip meets its neighbor at a cut, the
                // neighbor's frames beyond its trim play underneath the
                // transition, so a dissolve blends the two clips rather
                // than passing through what is below the layer. Without
                // spare frames there is nothing to show, and the transition
                // plays over the layers below. A nested neighbor draws its
                // own (see `jointUnderlay`), so `spare` has none for it.
                let durations = clipStack.edges == nil ? (leading: CMTime.zero, trailing: CMTime.zero) : clip.effectiveTransitionDurations(lead: lead)
                if durations.leading > .zero, let previous = project.predecessor(joining: clip, among: clips),
                   let node = try await spare(
                       previous, from: previous.trimEnd, at: clip.startOffset, for: durations.leading,
                       stack: stack(of: previous), host: underlay
                   ) {
                    underlayNodes.append(node)
                }
                if durations.trailing > .zero, let next = project.successor(joining: clip, among: clips),
                   let node = try await spare(
                       next, from: CMTimeSubtract(next.trimStart, durations.trailing),
                       at: CMTimeSubtract(clip.endOffset, durations.trailing), for: durations.trailing,
                       stack: stack(of: next), host: underlay
                   ) {
                    underlayNodes.append(node)
                }

                switch clip.source {
                case .media(let mediaID):
                    let still = try await stillDraw(of: clip, project: project, in: timeline)
                    let main: (Placement, CGAffineTransform)?
                    if still != nil {
                        main = nil
                    } else if clip.isRetimed {
                        main = try await retimedPlacement(
                            of: clip, project: project, frameSize: timeline.frameSize, frameDuration: timeline.frameDuration,
                            window: window, offset: offset,
                            includesVideo: clip.streams != .audio, includesAudio: clip.streams != .video
                        )
                    } else {
                        main = try await mediaPlacement(
                            of: clip, from: clip.trimStart, at: clip.startOffset, for: clip.trimmedDuration,
                            project: project, frameSize: timeline.frameSize, frameDuration: timeline.frameDuration, window: window, offset: offset,
                            includesVideo: clip.streams != .audio, includesAudio: clip.streams != .video
                        )
                    }
                    if let (placement, base) = main {
                        if silent || clip.soundMuted { placement.includesAudio = false }
                        // A retimed clip's sound is silent, or played at its
                        // new speed with or without its pitch changing.
                        if clip.isRetimed, clip.time.sound == .mute || clip.isReversed { placement.includesAudio = false }
                        if placement.includesAudio {
                            let sound = placement.copy()
                            sound.includesVideo = false
                            var sounds = [sound]
                            // The sound before its in point and after its out
                            // point that a crossfade at a joined cut plays;
                            // a retimed clip's at its speed there, through
                            // its own time map, on the same track so it
                            // takes the same pitch algorithm (F165).
                            if clip.isRetimed {
                                let reaches = [
                                    CMTimeRange(start: CMTimeSubtract(clip.startOffset, audioFades.head), duration: audioFades.head),
                                    CMTimeRange(start: clip.endOffset, duration: audioFades.tail),
                                ]
                                for (index, reach) in reaches.enumerated() where reach.duration > .zero {
                                    if let (beyond, _) = try await retimedPlacement(
                                        of: clip, over: reach, project: project, frameSize: timeline.frameSize,
                                        frameDuration: timeline.frameDuration, window: window, offset: offset,
                                        includesVideo: false, includesAudio: true
                                    ) {
                                        if index == 0 { sounds.insert(beyond, at: 0) } else { sounds.append(beyond) }
                                    }
                                }
                            } else {
                                if audioFades.head > .zero, let (head, _) = try await mediaPlacement(
                                    of: clip, from: CMTimeSubtract(clip.trimStart, audioFades.head),
                                    at: CMTimeSubtract(clip.startOffset, audioFades.head), for: audioFades.head,
                                    project: project, frameSize: timeline.frameSize, frameDuration: timeline.frameDuration, window: window, offset: offset,
                                    includesVideo: false, includesAudio: true
                                ) {
                                    sounds.insert(head, at: 0)
                                }
                                if audioFades.tail > .zero, let (tail, _) = try await mediaPlacement(
                                    of: clip, from: clip.trimEnd, at: clip.endOffset, for: audioFades.tail,
                                    project: project, frameSize: timeline.frameSize, frameDuration: timeline.frameDuration, window: window, offset: offset,
                                    includesVideo: false, includesAudio: true
                                ) {
                                    sounds.append(tail)
                                }
                            }
                            let pitch: AVAudioTimePitchAlgorithm? = clip.isRetimed ? (clip.time.sound == .changePitch ? .varispeed : .spectral) : nil
                            clipSound.append(TrackHost(placements: sounds, volume: [clipVolume] + fadeStages + volume, pitch: pitch))
                            placement.includesAudio = false
                        }
                        own.placements.append(placement)
                        if placement.includesVideo {
                            let media = project.mediaClip(id: mediaID)
                            var extras = PlacementExtras(
                                frameDuration: Timeline.frameDuration(for: media.map { $0.frameRate > 0 ? $0.frameRate : timeline.frameRate } ?? timeline.frameRate),
                                alignmentOffset: media?.alignmentOffset ?? .zero,
                                // Footage that runs on has no next shot.
                                trimEnd: placement.fold == nil ? clip.trimEnd : nil,
                                fold: placement.fold?.times
                            )
                            func copy(_ delay: CMTime, inFileBy fileShift: CMTime = .zero) -> Placement {
                                let copy = placement.shifted(by: delay, inFileBy: fileShift)
                                copy.includesAudio = false
                                // Delayed past the clip's end, it is never
                                // seen, and is drawn from no track.
                                if !copy.pieces.isEmpty { copyHosts.append(TrackHost(placements: [copy])) }
                                return copy
                            }
                            // Blend mixes the frame the footage is at with the
                            // one after it.
                            if clip.time.frameBlending != .off {
                                extras.next = copy(.zero, inFileBy: extras.frameDuration)
                                extras.opticalFlow = clip.time.frameBlending == .opticalFlow
                            }
                            // Echo and trails are the footage again, later in
                            // time, so each moment has an earlier one to show.
                            if let echo = clip.time.echo?.clamped {
                                extras.echoes = (1...echo.count).map { k in
                                    (copy(CMTimeMultiply(echo.delay, multiplier: Int32(k))), pow(echo.decay, Double(k)))
                                }
                            }
                            if let trails = clip.shutter.trails?.clamped {
                                extras.trails = (1...trails.count).map { k in
                                    (copy(CMTimeMultiply(trails.delay, multiplier: Int32(k))), pow(trails.decay, Double(k)))
                                }
                            }
                            // Feedback and Slit-Scan draw from earlier
                            // moments, shared where they ask for the same;
                            // Flow Smear measures to frames ahead.
                            let delays = Set(clip.effects.flatMap { $0.momentDelays(frame: timeline.frameDuration) }).sorted()
                            extras.moments = delays.map { copy($0) }
                            if let ahead = clip.effects.compactMap(\.framesAhead).max() {
                                extras.ahead = copy(.zero, inFileBy: CMTimeMultiply(extras.frameDuration, multiplier: Int32(ahead)))
                            }
                            ownNodes.append(BuildNode(
                                content: .media(placement, base: base, extras: extras), stack: clipStack, range: .invalid,
                                owner: owner, layerID: layer.id, inputs: inputs
                            ))
                        }
                    }
                    if let still, project.playsVideo(clip) {
                        let shown = CMTimeRange(start: clip.startOffset, end: clip.endOffset).intersection(window)
                        if shown.isValid, shown.duration > .zero {
                            // Its trails are its own picture at earlier
                            // moments; a still has no other frames to blend
                            // or echo.
                            let trails = (clip.shutter.trails?.clamped).map { trails in
                                (1...trails.count).map { k in (delay: CMTimeMultiply(trails.delay, multiplier: Int32(k)), strength: pow(trails.decay, Double(k))) }
                            } ?? []
                            ownNodes.append(BuildNode(
                                content: .still(still.picture, url: still.url, base: still.base, frozen: still.frozen, trails: trails), stack: clipStack,
                                range: CMTimeRange(start: CMTimeAdd(shown.start, offset), duration: shown.duration),
                                owner: owner, layerID: layer.id, inputs: inputs
                            ))
                        }
                    }
                    // A way in that joins the clip before may start before
                    // the cut, playing this clip's frames before its in
                    // point over the clip before.
                    if lead > .zero, project.playsVideo(clip), let node = try await spare(
                        clip, from: CMTimeSubtract(clip.trimStart, lead), at: CMTimeSubtract(clip.startOffset, lead), for: lead,
                        stack: clipStack, host: overlay
                    ) {
                        overlayNodes.append(node)
                    }
                case .timeline(let nestedID):
                    guard let nested = project.timeline(id: nestedID) else { continue }
                    let outerStages = [clipVolume] + fadeStages + volume
                    let (parts, inner) = try await flattenNested(
                        nested, clip: clip, project: project, visiting: visiting, nesting: nesting, visible: visible, offset: offset,
                        in: timeline, outer: outerStages, owner: owner,
                        // Its picture alone, once its sound is detached.
                        // Retimed, it can be silent as a media clip is.
                        silent: silent || clip.soundMuted || clip.streams == .video
                            || (clip.isRetimed && (clip.time.sound == .mute || clip.isReversed))
                    )
                    // Its detached sound alone: the tracks' sound, and
                    // nothing drawn.
                    if clip.streams == .audio {
                        for host in inner {
                            for placement in host.placements { placement.includesVideo = false }
                            host.placements = host.placements.filter(\.includesAudio)
                        }
                        nestedHosts += inner.filter { !$0.placements.isEmpty }
                        continue
                    }
                    nestedHosts += inner
                    /// The nested timeline drawn over `range` of this
                    /// timeline's time, from the children flattened above:
                    /// a group only draws within its range. One for each of
                    /// a pattern's parts there.
                    func groups(over range: CMTimeRange, stack: ClipStack) -> [BuildNode] {
                        parts.compactMap { part in
                            let shown = range.intersection(window).intersection(part.range)
                            guard !part.children.isEmpty, shown.isValid, shown.duration > .zero else { return nil }
                            return BuildNode(
                                content: .group(
                                    frameSize: nested.frameSize, toOuter: fitTransform(from: nested.frameSize, to: timeline.frameSize),
                                    passThrough: clip.passThrough && part.pattern == nil, children: part.children, pattern: part.pattern
                                ),
                                stack: stack,
                                range: CMTimeRange(start: CMTimeAdd(shown.start, offset), duration: shown.duration),
                                owner: owner,
                                layerID: layer.id,
                                inputs: inputs
                            )
                        }
                    }
                    ownNodes += groups(over: CMTimeRange(start: clip.startOffset, end: clip.endOffset), stack: clipStack)
                    // Its frames before its in point over the clip before,
                    // and under its neighbors' transitions at its cuts, as
                    // a media neighbor's are below.
                    if lead > .zero {
                        overlayNodes += groups(over: CMTimeRange(start: CMTimeSubtract(clip.startOffset, lead), end: clip.startOffset), stack: clipStack)
                    }
                    if underReach.head > .zero {
                        underlayNodes += groups(over: CMTimeRange(start: CMTimeSubtract(clip.startOffset, underReach.head), end: clip.startOffset), stack: stack(of: clip))
                    }
                    if underReach.tail > .zero {
                        underlayNodes += groups(over: CMTimeRange(start: clip.endOffset, duration: underReach.tail), stack: stack(of: clip))
                    }
                case .graphic:
                    // Transparency, which its stack draws shapes on.
                    ownNodes.append(BuildNode(
                        content: .graphic, stack: clipStack,
                        range: CMTimeRange(start: CMTimeAdd(visible.start, offset), duration: visible.duration),
                        owner: owner, layerID: layer.id, inputs: inputs
                    ))
                case .adjustment:
                    // No picture: its stack is applied to the layers it
                    // reaches while it plays.
                    let reached = project.reach(of: clip, on: layer, in: timeline)
                    ownNodes.append(BuildNode(
                        content: .adjustment(reachedLayerIDs: Set(reached.layers.map(\.id)), reachesAll: reached.all),
                        stack: clipStack,
                        range: CMTimeRange(start: CMTimeAdd(visible.start, offset), duration: visible.duration),
                        owner: owner,
                        layerID: layer.id,
                        inputs: inputs
                    ))
                }
            }

            drawn[layer.id] = overlayNodes + ownNodes + underlayNodes
            hosts += [overlay, own, underlay].filter { !$0.placements.isEmpty }
            hosts += clipSound
            hosts += copyHosts
            hosts += nestedHosts
        }
        return try stacked(drawn, in: timeline)
    }

    /// The clips of a timeline's layers, by layer, as they are drawn, top
    /// first: a masked layer's in one node with its mask's, and those of a
    /// layer that only masks others left out.
    static func stacked(_ drawn: [UUID: [BuildNode]], in timeline: Timeline) throws -> [BuildNode] {
        let masks = timeline.maskLayerIDs
        guard !masks.isEmpty else { return timeline.layers.flatMap { drawn[$0.id] ?? [] } }
        guard timeline.layerMaskingItself == nil else { throw CompositionError.cyclicMask }
        var finished: [UUID: [BuildNode]] = [:]
        let maskIDs = Dictionary(uniqueKeysWithValues: masks.map { ($0, UUID()) })
        /// A layer's clips, cut by its mask, `depth` masks inside one
        /// another. Hidden, a mask cuts nothing.
        func clips(of layer: TimelineLayer, depth: Int) throws -> [BuildNode] {
            if let made = finished[layer.id] { return made }
            guard depth <= NestingLimit.deepest else { throw CompositionError.stackedTooDeep }
            var nodes = drawn[layer.id] ?? []
            if let mode = layer.mask?.mode, let mask = timeline.maskLayer(of: layer.id), !mask.isHidden {
                let cutting = try clips(of: mask, depth: depth + 1)
                if let first = nodes.first {
                    nodes = [BuildNode(
                        content: .masked(
                            clips: nodes, mask: cutting, mode: mode, maskID: maskIDs[mask.id] ?? UUID(),
                            isShared: timeline.layersMasked(by: mask.id).count > 1
                        ),
                        stack: .none, range: .invalid, owner: first.owner, layerID: layer.id
                    )]
                }
            }
            finished[layer.id] = nodes
            return nodes
        }
        return try timeline.layers.flatMap { layer in
            masks.contains(layer.id) && !layer.showsAsMask ? [] : try clips(of: layer, depth: 0)
        }
    }

    /// How far a nested timeline's clip plays under its neighbors'
    /// transitions at joined cuts: before its start under the way out of
    /// the clip before, and past its end under the way in of the clip
    /// after. These are the lengths a media neighbor's spare footage is
    /// placed for in `flatten`; a nested timeline has as much as it is
    /// long beyond its trims, which `fittedJoint` already kept them to.
    static func jointUnderlay(of clip: TimelineClip, among clips: [TimelineClip], project: EditingProject) -> (head: CMTime, tail: CMTime) {
        var head = CMTime.zero, tail = CMTime.zero
        if let previous = project.predecessor(joining: clip, among: clips) {
            head = previous.effectiveTransitionDurations(lead: project.joinedLead(of: previous, among: clips) ?? .zero).trailing
        }
        if let next = project.successor(joining: clip, among: clips) {
            tail = next.effectiveTransitionDurations(lead: project.joinedLead(of: next, among: clips) ?? .zero).leading
        }
        return (head, tail)
    }

    /// A media clip's frames from `sourceStart` (in its asset's original
    /// time) placed at `placedStart` in the timeline for `duration`, cut to
    /// the window, with the transform that orients and fits them into the
    /// timeline's frame. Nil when it falls outside the window, the clip
    /// isn't media, or its file is missing. Frames past either end of the
    /// file are dropped when the tracks are built, unless the clip's
    /// footage runs on (`SourceFold`).
    static func mediaPlacement(
        of clip: TimelineClip,
        from sourceStart: CMTime,
        at placedStart: CMTime,
        for duration: CMTime,
        project: EditingProject,
        frameSize: CGSize,
        frameDuration: CMTime,
        window: CMTimeRange,
        offset: CMTime,
        includesVideo: Bool,
        includesAudio: Bool
    ) async throws -> (Placement, CGAffineTransform)? {
        guard case .media(let mediaID) = clip.source,
              let media = project.mediaClip(id: mediaID), media.kind != .image, let url = media.url
        else {
            return nil
        }
        let visible = CMTimeRange(start: placedStart, duration: duration).intersection(window)
        guard visible.isValid, visible.duration > .zero else { return nil }
        let intoClip = CMTimeSubtract(visible.start, placedStart)
        guard let info = try await trackInfo(of: media, at: url) else { return nil }
        let wanted = CMTimeRange(start: media.fileTime(forSourceTime: CMTimeAdd(sourceStart, intoClip)), duration: visible.duration)
        let base = info.orientedTransform
            .concatenating(fitTransform(from: info.orientedSize, to: frameSize))
        var pieces = [Placement.Piece(file: wanted, at: CMTimeAdd(visible.start, offset), duration: visible.duration)]
        let fold = clip.sourceFold(in: media)
        if let fold {
            if let round = fold.shortestRound, round < frameDuration {
                // Round more than once a frame: only the moment each frame
                // starts at is seen.
                pieces = everyFrame(of: visible, frameDuration: frameDuration).map { a, b in
                    Placement.Piece(
                        file: CMTimeRange(start: CMTimeAdd(wanted.start, CMTimeSubtract(a, visible.start)), duration: reversedPieceSpan),
                        at: CMTimeAdd(a, offset), duration: CMTimeSubtract(b, a)
                    )
                }
            }
            pieces = pieces.flatMap { $0.folded(by: fold, alignment: media.alignmentOffset) }
            guard !pieces.isEmpty else { return nil }
        }
        let placement = Placement(info: info, pieces: pieces, includesVideo: includesVideo, includesAudio: includesAudio)
        placement.fold = fold.map { ($0, media.alignmentOffset) }
        return (placement, base)
    }

    /// `range` cut into frames, the last what is left.
    static func everyFrame(of range: CMTimeRange, frameDuration: CMTime) -> [(CMTime, CMTime)] {
        var frames: [(CMTime, CMTime)] = []
        var from = range.start
        while from < range.end {
            var to = CMTimeMinimum(CMTimeAdd(from, frameDuration), range.end)
            if CMTimeSubtract(range.end, to).seconds < shortestPiece { to = range.end }
            frames.append((from, to))
            from = to
        }
        return frames
    }

    /// What is known of the tracks of `media`'s file at `url`, for anything
    /// that plays it: nil for a file that is gone while building for the
    /// viewer, which leaves a gap (see `skipsMissingMedia`).
    private static func trackInfo(of media: MediaClip, at url: URL) async throws -> MediaTrackInfo? {
        do {
            return try await MediaTrackCache.shared.info(for: url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A file that is there but unreadable is a real failure.
            guard !FileManager.default.fileExists(atPath: url.path) else { throw error }
            if skipsMissingMedia { return nil }
            throw CompositionError.missingMedia(media.name)
        }
    }

    /// A retimed media clip's footage, cut to the window: one piece playing
    /// the file at the clip's speed, or for a speed that changes, a piece
    /// for every few frames each at the speed it has there.
    static func retimedPlacement(
        of clip: TimelineClip,
        over range: CMTimeRange? = nil,
        project: EditingProject,
        frameSize: CGSize,
        frameDuration: CMTime,
        window: CMTimeRange,
        offset: CMTime,
        includesVideo: Bool,
        includesAudio: Bool
    ) async throws -> (Placement, CGAffineTransform)? {
        guard case .media(let mediaID) = clip.source,
              let media = project.mediaClip(id: mediaID), media.kind != .image, let url = media.url
        else {
            return nil
        }
        let visible = (range ?? CMTimeRange(start: clip.startOffset, end: clip.endOffset)).intersection(window)
        guard visible.isValid, visible.duration > .zero else { return nil }
        guard let info = try await trackInfo(of: media, at: url) else { return nil }

        let fold = clip.sourceFold(in: media)
        /// Where the timeline frame that `time` is in ends, or the clip does.
        func frameEnd(after time: CMTime) -> CMTime {
            let into = CMTimeSubtract(time, visible.start).seconds / frameDuration.seconds
            // A frame's start may be a rounding short of it.
            let frame = Int32(clamping: Int64((into + 1e-4).rounded(.down)) + 1)
            return CMTimeMinimum(CMTimeAdd(visible.start, CMTimeMultiply(frameDuration, multiplier: frame)), visible.end)
        }
        func piece(from a: CMTime, to b: CMTime, readsMoment: Bool) -> Placement.Piece {
            // Backwards, a frame shows the moment at its own end, also in a
            // piece that a step or a loop point ends partway through it.
            let shownTo = clip.isReversed ? frameEnd(after: a) : b
            let first = clip.sourceTime(atTimelineTime: a), last = clip.sourceTime(atTimelineTime: shownTo)
            // A piece plays its span of the source from its lower end, which
            // is what the clip shows at `a` (`shownSourceTime`): forwards its
            // start, backwards a frame's worth below it. Backwards it played
            // from its edge time instead, the exclusive out point at the
            // clip's start, so a backwards clip began on the next shot's
            // first frame and never showed its own first (F106).
            let lower = CMTimeMinimum(first, last)
            // Backwards, a piece reads only the moment it shows, stretched
            // over its frame, as a still is. Reading its whole span, an
            // export, which reads the file in order, showed a frame that
            // began inside the span on the next timeline frame, one frame
            // out of order, and at the clip's start one past its out point;
            // the viewer, which seeks, didn't (code-review-notes.md, F135).
            let span = readsMoment ? Self.reversedPieceSpan : CMTimeSubtract(max(first, last), lower)
            let start = readsMoment
                ? CMTimeConvertScale(media.fileTime(forSourceTime: lower), timescale: Self.reversedPieceTimescale, method: .roundHalfAwayFromZero)
                : media.fileTime(forSourceTime: lower)
            return Placement.Piece(
                file: CMTimeRange(start: start, duration: span),
                at: CMTimeAdd(a, offset), duration: CMTimeSubtract(b, a)
            )
        }
        let edges = retimedEdges(of: clip, over: visible, frameDuration: frameDuration)
        var pieces = zip(edges, edges.dropFirst()).map { piece(from: $0, to: $1, readsMoment: clip.isReversed) }
        if let fold {
            if !clip.isReversed, let round = fold.shortestRound, let whole = pieces.first,
               round.seconds * whole.duration.seconds < frameDuration.seconds * whole.file.duration.seconds {
                // Round more than once a frame, as in `mediaPlacement`.
                pieces = everyFrame(of: visible, frameDuration: frameDuration).map { piece(from: $0, to: $1, readsMoment: true) }
            }
            pieces = pieces.flatMap { $0.folded(by: fold, alignment: media.alignmentOffset) }
            guard !pieces.isEmpty else { return nil }
        }
        let base = info.orientedTransform.concatenating(fitTransform(from: info.orientedSize, to: frameSize))
        let placement = Placement(info: info, pieces: pieces, includesVideo: includesVideo, includesAudio: includesAudio)
        placement.fold = fold.map { ($0, media.alignmentOffset) }
        return (placement, base)
    }

    /// How much of the file a backwards piece reads at the moment it
    /// shows: far less than any frame.
    static let reversedPieceSpan = CMTime(value: 1, timescale: 48_000)

    /// The timescale a backwards piece's read starts on: a multiple of
    /// 48 000 (`reversedPieceSpan`) and of the common frame rates (24,
    /// 25, 30, 50, 60 and their 1000/1001), so a piece stretched over its
    /// frame keeps the frame exactly, at about 4 µs from the moment shown.
    /// Read from a moment in nanoseconds, as at a speed of −37.5%, the
    /// stretched piece came out cut to the microsecond, leaving an empty
    /// edit of 667 ns before the next; and a reader passing those pieces
    /// through stalled for good in about one read of fourteen
    /// (code-review-notes.md, F138).
    static let reversedPieceTimescale: CMTimeScale = 240_000

    /// The shortest stretch of a timeline given a retimed piece of its
    /// own, in seconds: far less than any frame, far more than a time's
    /// rounding to the nanosecond.
    static let shortestPiece = 1e-6

    /// Where a retimed clip's pieces start and end across `visible`, in its
    /// timeline's time, first and last included: each piece plays at one
    /// speed. A clip whose speed is steady is one piece.
    static func retimedEdges(of clip: TimelineClip, over visible: CMTimeRange, frameDuration: CMTime) -> [CMTime] {
        guard clip.isReversed || clip.time.speed.isAnimated else { return [visible.start, visible.end] }
        // A composition can't play footage backwards, so backwards
        // footage is a piece for every frame, each placed after the
        // one that follows it in the file. A ramp is a piece for every
        // frame too, so each frame starts on the clip's own time map:
        // with a piece every four frames, the straight line between the
        // ends strayed from the curve, and a frame inside showed the next
        // source frame where keyframes read the one before
        // (code-review-notes.md, F136).
        let step = frameDuration
        // A piece plays at one speed, so one also ends where a hold
        // keyframe's step does, rather than spreading the jump over it.
        let keyframes = clip.time.speed.keyframes
        // A looped clip repeats them in every iteration, and jumps from the
        // speed one ends at to the speed the next begins at.
        let held = zip(keyframes, keyframes.dropFirst()).filter { $0.0.hold }.map(\.1.time)
        var steps = held.flatMap { clip.sourceTimes(playing: $0) }.map { clip.timelineTime(forSourceTime: $0) }
        steps += clip.loopPoints(atMost: .max)
        steps = steps.filter { visible.containsTime($0) }.sorted()
        // One this close to a frame's edge is taken to be on it: the piece
        // between them would be too short to stretch.
        let least = CMTime(value: 1, timescale: 1000)
        var nextStep = 0
        // Frames are counted from the start, not from the last edge: after
        // a step inside a frame, every piece began that far into its frame,
        // and showed the moment there instead of the frame's own.
        var frame: Int32 = 1
        var edges = [visible.start]
        var cursor = visible.start
        while cursor < visible.end {
            var end = CMTimeMinimum(CMTimeAdd(visible.start, CMTimeMultiply(step, multiplier: frame)), visible.end)
            // What is left past a frame too short to be a piece (a clip's
            // end rounded to the nanosecond, 0.3 ns past its last frame)
            // ends the piece before it instead. A piece of its own couldn't
            // be stretched that short, kept the length it reads, 1/48000 s,
            // and gave an export a frame more than the timeline holds
            // (code-review-notes.md, F138).
            // With retimed lengths exact (F140) this shouldn't be needed;
            // it is logged so a regression shows.
            if end < visible.end, visible.end.seconds - end.seconds < Self.shortestPiece {
                exportLog.error("""
                    A retimed clip's end was \((visible.end.seconds - end.seconds) * 1e9, format: .fixed(precision: 2)) ns \
                    past a frame (\(visible.end.value)/\(visible.end.timescale) s); it ends the piece before it
                    """)
                end = visible.end
            }
            while nextStep < steps.count, steps[nextStep] <= CMTimeAdd(cursor, least) { nextStep += 1 }
            if nextStep < steps.count, steps[nextStep] < CMTimeSubtract(end, least) { end = steps[nextStep] } else { frame += 1 }
            edges.append(end)
            cursor = end
        }
        return edges
    }

    /// The source time of a clip whose speed changes at each root time, on
    /// the pieces its sound is placed in across `window`; nil for a clip
    /// at a steady speed, which one rate describes, or one not in `window`.
    static func mixTimeMap(
        of clip: TimelineClip, reach: (head: CMTime, tail: CMTime) = (.zero, .zero),
        window: CMTimeRange, offset: CMTime, frameDuration: CMTime
    ) -> MixTimeMap? {
        guard clip.time.speed.isAnimated, !clip.isReversed else { return nil }
        let placed = CMTimeRange(start: CMTimeSubtract(clip.startOffset, reach.head), end: CMTimeAdd(clip.endOffset, reach.tail))
        let visible = placed.intersection(window)
        guard visible.isValid, visible.duration > .zero else { return nil }
        let edges = retimedEdges(of: clip, over: visible, frameDuration: frameDuration)
        return MixTimeMap(
            root: edges.map { CMTimeAdd($0, offset).seconds },
            source: edges.map { clip.sourceTime(atTimelineTime: $0).seconds }
        )
    }

    /// A still clip's picture for `timeline`, decoded, with the transform that
    /// fits it into the timeline's frame. Nil when the clip isn't a still,
    /// or its file is missing while building for the viewer (see
    /// `skipsMissingMedia`).
    static func stillDraw(
        of clip: TimelineClip, project: EditingProject, in timeline: Timeline
    ) async throws -> (picture: StillPicture, url: URL, base: CGAffineTransform, frozen: FrozenDraw?)? {
        guard case .media(let mediaID) = clip.source, let media = project.mediaClip(id: mediaID), media.kind == .image else {
            return nil
        }
        guard let url = media.url, FileManager.default.fileExists(atPath: url.path) else {
            if skipsMissingMedia { return nil }
            throw CompositionError.missingMedia(media.name)
        }
        guard let picture = await StillImages.shared.picture(
            at: url, page: clip.page, frameSize: timeline.frameSize, colorSpace: timeline.colorSpace
        ) else {
            throw MediaImportError.unreadableImage
        }
        return (picture, url, fitTransform(from: picture.size, to: timeline.frameSize), try await frozenDraw(of: media, project: project, in: timeline))
    }

    /// The frame of video `still` is, when it is a freeze frame's. Nil,
    /// rather than a failure, when the video can't be read: the still is
    /// drawn without it, and only a Subject Mask has nothing to cut to.
    private static func frozenDraw(of still: MediaClip, project: EditingProject, in timeline: Timeline) async throws -> FrozenDraw? {
        guard let from = project.frozenFrame(of: still, rate: timeline.frameRate) else { return nil }
        do {
            let info = try await MediaTrackCache.shared.info(for: from.url)
            return FrozenDraw(
                url: from.url, frame: from.frame,
                base: info.orientedTransform.concatenating(fitTransform(from: info.orientedSize, to: timeline.frameSize))
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    /// Scales `source` to fit inside `target` (aspect-preserving) and centers
    /// it (`CGAffineTransform.fitting`, which the viewer's handles share).
    static func fitTransform(from source: CGSize, to target: CGSize) -> CGAffineTransform {
        .fitting(source, into: target)
    }

    /// The footage an effect takes, for the stretch of the timeline `visible`
    /// where its clip is: it starts with the clip, `input.offset` into itself,
    /// and plays at its own speed. At its end it holds its last frame, or
    /// plays again from its start when it loops. Nil when the asset has no
    /// file or no pictures.
    static func inputPlacement(
        _ assetID: UUID,
        input: EffectInput,
        clip: TimelineClip,
        visible: CMTimeRange,
        project: EditingProject,
        frameSize: CGSize,
        offset: CMTime
    ) async throws -> (Placement, CGAffineTransform)? {
        guard let media = project.mediaClip(id: assetID), media.kind == .video, let url = media.url else { return nil }
        guard let info = try await trackInfo(of: media, at: url) else { return nil }
        guard info.video != nil, media.sourceEnd > .zero else { return nil }

        let frame = Timeline.frameDuration(for: media.frameRate > 0 ? media.frameRate : 24)
        let length = media.sourceEnd
        var position = CMTimeAdd(input.offset, CMTimeSubtract(visible.start, clip.startOffset))
        var left = visible.duration
        var at = CMTimeAdd(visible.start, offset)
        var pieces: [Placement.Piece] = []
        if input.loops {
            position = CMTime(seconds: position.seconds.truncatingRemainder(dividingBy: length.seconds), preferredTimescale: 240_000)
        }
        while left > .zero, pieces.count < 4000 {
            if position < length {
                let span = CMTimeMinimum(left, CMTimeSubtract(length, position))
                pieces.append(Placement.Piece(
                    file: CMTimeRange(start: media.fileTime(forSourceTime: position), duration: span), at: at, duration: span
                ))
                left = CMTimeSubtract(left, span)
                at = CMTimeAdd(at, span)
                position = CMTimeAdd(position, span)
            } else if !input.loops {
                // Past the end: its last frame, held for what remains.
                let last = CMTimeMaximum(.zero, CMTimeSubtract(length, frame))
                pieces.append(Placement.Piece(
                    file: CMTimeRange(start: media.fileTime(forSourceTime: last), duration: frame), at: at, duration: left
                ))
                left = .zero
            } else {
                position = .zero
            }
        }
        guard !pieces.isEmpty else { return nil }
        let base = info.orientedTransform.concatenating(fitTransform(from: info.orientedSize, to: frameSize))
        return (Placement(info: info, pieces: pieces, includesVideo: true, includesAudio: false), base)
    }
}
