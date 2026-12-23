import CoreMedia
import Foundation

// Timelines inside timelines, as the browser's Timelines tab shows them,
// and duplicating a timeline.

extension EditingProject {
    /// The timelines `timelineID` embeds directly as clips, each once, in
    /// the order they first appear from the top layer down.
    func embeddedTimelines(in timelineID: UUID) -> [UUID] {
        guard let timeline = timeline(id: timelineID) else { return [] }
        var found: [UUID] = []
        for layer in timeline.layers {
            for clip in layer.clips {
                if case .timeline(let nestedID) = clip.source, !found.contains(nestedID), self.timeline(id: nestedID) != nil {
                    found.append(nestedID)
                }
            }
        }
        return found
    }

    /// The timelines `timelineID` is inside, outermost first, as the
    /// Timelines tab lists it: each nested timeline under the timeline
    /// nearest the top that embeds it. Empty for a timeline nothing
    /// embeds. The breadcrumb of a timeline opened other than from its clip.
    func containingTimelines(of timelineID: UUID) -> [UUID] {
        // Breadth first from the top, so each goes to its shallowest
        // parent; claiming each once also stops a cycle.
        let top = topLevelTimelines
        var claimed = Set(top)
        var parents: [UUID: UUID] = [:]
        var queue = top[...]
        while let parent = queue.popFirst() {
            for child in embeddedTimelines(in: parent) where !claimed.contains(child) {
                claimed.insert(child)
                parents[child] = parent
                queue.append(child)
            }
        }
        var path: [UUID] = []
        var current = timelineID
        while let parent = parents[current] {
            path.insert(parent, at: 0)
            current = parent
        }
        return path
    }

    /// `timelineID` and every timeline its picture or sound is drawn from,
    /// however deep: those it embeds as clips, and those its clips' effects
    /// take as inputs. A preview of it changes only when one of these does.
    func timelinesDrawn(from timelineID: UUID) -> Set<UUID> {
        var found: Set<UUID> = []
        var queue = [timelineID]
        while let id = queue.popLast() {
            guard !found.contains(id), let timeline = timeline(id: id) else { continue }
            found.insert(id)
            for layer in timeline.layers {
                for clip in layer.clips {
                    if case .timeline(let nestedID) = clip.source { queue.append(nestedID) }
                    for effect in clip.effects {
                        if case .timeline(let inputID) = effect.input?.source { queue.append(inputID) }
                    }
                }
            }
        }
        return found
    }

    /// The stretches of `timelineID` (in its own time) that clips embedding
    /// it play, in any timeline, in no particular order: what the browser
    /// underlines, as it does the media timelines use.
    func usedRanges(ofTimeline timelineID: UUID) -> [CMTimeRange] {
        timelines.flatMap { timeline in
            timeline.layers.flatMap { layer in
                layer.clips.compactMap { clip -> CMTimeRange? in
                    guard case .timeline(let nestedID) = clip.source, nestedID == timelineID else { return nil }
                    return CMTimeRange(start: clip.trimStart, end: clip.trimEnd)
                }
            }
        }
    }

    /// The timelines no other timeline embeds, the main one first: the top
    /// of the Timelines tab, with what each embeds under it.
    var topLevelTimelines: [UUID] {
        let embedded = Set(timelines.flatMap { embeddedTimelines(in: $0.id) })
        let others = timelines.map(\.id).filter { !embedded.contains($0) && $0 != rootTimelineID }
        return (timeline(id: rootTimelineID) == nil ? [] : [rootTimelineID]) + others
    }

    /// Puts a copy of a timeline right after it, named as the Finder names
    /// a copy, with new IDs for it, its layers and its clips (see
    /// `TimelineClip.duplicated()`). An adjustment clip that reached a layer
    /// reaches that layer's copy, a layer masked by one is masked by its copy, and an effect that listens to, or follows
    /// the beats of, one of its layers or clips does the copy's. Timelines it embeds are shared, not
    /// copied, as clips of them anywhere else are. Returns the copy's ID.
    @discardableResult
    mutating func duplicateTimeline(_ timelineID: UUID) -> UUID? {
        guard let index = timelines.firstIndex(id: timelineID) else { return nil }
        var copy = timelines[index]
        copy.id = UUID()
        copy.name = Self.copyName(of: copy.name, among: timelines.map(\.name))
        // The music is the whole project's: the copy has it already.
        copy.layers.removeAll { $0.kind == .music }
        var layerIDs: [UUID: UUID] = [:]
        for l in copy.layers.indices {
            let newID = UUID()
            layerIDs[copy.layers[l].id] = newID
            copy.layers[l].id = newID
            copy.layers[l].clips = copy.layers[l].clips.map { $0.duplicated(keepingJoins: true) }
            copy.layers[l].audioEffects = copy.layers[l].audioEffects.map { $0.duplicated() }
        }
        var before = timelines[index]
        before.layers.removeAll { $0.kind == .music }
        copy.renewJoins(from: before)
        for l in copy.layers.indices {
            if case .layer(let mask)? = copy.layers[l].mask?.source {
                if let renewed = layerIDs[mask] { copy.layers[l].mask?.source = .layer(renewed) } else { copy.layers[l].mask = nil }
            }
            for c in copy.layers[l].clips.indices {
                if let reach = copy.layers[l].clips[c].reach { copy.layers[l].clips[c].reach = layerIDs[reach] }
            }
        }
        copy.sections = copy.sections.map { section in
            var renewed = section
            renewed.id = UUID()
            return renewed
        }
        // Told before anything moves, by the original's own references.
        let original = timelines[index]
        let upToDate = original.layers.flatMap(\.clips).flatMap { clip in
            clip.effects.filter { effect in
                effect.keyframing?.readPrint.map { $0 == keyframingReadPrint(of: effect, in: clip, of: original) } ?? false
            }.map(\.id)
        }
        let copied = copy.follow(copyOf: original, layers: layerIDs)
        timelines.insert(copy, at: index + 1)
        // Where its keyframes matched what they were made from, they match
        // the copies of it: no expression runs again for the copy's IDs.
        let current = Set(upToDate.compactMap { copied[$0] })
        for l in copy.layers.indices {
            for c in copy.layers[l].clips.indices {
                for e in copy.layers[l].clips[c].effects.indices where current.contains(copy.layers[l].clips[c].effects[e].id) {
                    let clip = copy.layers[l].clips[c]
                    let read = keyframingReadPrint(of: clip.effects[e], in: clip, of: copy)
                    timelines[index + 1].layers[l].clips[c].effects[e].keyframing?.readPrint = read
                }
            }
        }
        return copy.id
    }

    /// "Main copy", then "Main copy 2" and on, as the Finder does.
    static func copyName(of name: String, among taken: [String]) -> String {
        let first = "\(name) copy"
        guard taken.contains(first) else { return first }
        var number = 2
        while taken.contains("\(first) \(number)") { number += 1 }
        return "\(first) \(number)"
    }
}

private extension Timeline {
    /// Has the effects of this copy of `original` that name its layers,
    /// clips, effects or controls name the copies: the layer whose beats
    /// they follow, what they listen to, and what an expression last read.
    /// `layers` gives each layer's copy. What isn't in the copy (the
    /// project's music, another timeline) stays as it was. Returns each
    /// effect's copy.
    mutating func follow(copyOf original: Timeline, layers layerIDs: [UUID: UUID]) -> [UUID: UUID] {
        var clipIDs: [UUID: UUID] = [:], effectIDs: [UUID: UUID] = [:], controlIDs: [UUID: UUID] = [:]
        for copied in layers {
            guard let source = original.layers.first(where: { layerIDs[$0.id] == copied.id }) else { continue }
            for (old, new) in zip(source.clips, copied.clips) {
                clipIDs[old.id] = new.id
                for (before, after) in zip(old.effects + old.audioEffects, new.effects + new.audioEffects) {
                    effectIDs[before.id] = after.id
                    for (b, a) in zip(before.controls, after.controls) { controlIDs[b.id] = a.id }
                }
            }
        }

        func heard(_ source: AudioKeysSource) -> AudioKeysSource {
            switch source {
            case .mix: .mix
            case .layer(let id): .layer(layerIDs[id] ?? id)
            case .clip(let id): .clip(clipIDs[id] ?? id)
            }
        }
        // Nil for something the copy doesn't have, read where it was.
        func kind(_ kind: KeyframingRead.Kind) -> KeyframingRead.Kind? {
            switch kind {
            case .control(let clip, let effect, let control):
                guard let clip = clipIDs[clip] else { return nil }
                return .control(clip: clip, effect: effectIDs[effect] ?? effect, control: controlIDs[control] ?? control)
            case .volume(let clip): return clipIDs[clip].map { .volume(clip: $0) }
            case .clip(let clip): return clipIDs[clip].map { .clip($0) }
            case .layer(let layer): return layerIDs[layer].map { .layer($0) }
            case .beats(let layer): return layerIDs[layer].map { .beats(layer: $0) }
            case .heard(let source):
                let mapped = heard(source)
                return source == .mix || mapped != source ? .heard(mapped) : nil
            case .settings, .layerNames: return kind
            }
        }
        func read(_ read: KeyframingRead) -> KeyframingRead {
            guard read.timeline == original.id, let kind = kind(read.kind) else { return read }
            return KeyframingRead(timeline: id, kind: kind)
        }

        for l in layers.indices {
            for c in layers[l].clips.indices {
                for e in layers[l].clips[c].effects.indices {
                    var effect = layers[l].clips[c].effects[e]
                    if let source = effect.listensTo { effect.listensTo = heard(source) }
                    if var setup = effect.keyframing {
                        setup.audioSource = setup.audioSource.map(heard)
                        setup.beatLayer = setup.beatLayer.map { layerIDs[$0] ?? $0 }
                        setup.reads = setup.reads.map(read)
                        effect.keyframing = setup
                    }
                    layers[l].clips[c].effects[e] = effect
                }
            }
        }
        return effectIDs
    }
}
