import CoreMedia
import Foundation

// One score for the whole project (see docs/project-music.md). Main keeps
// the Music layers; every other timeline shows, plays and edits the same
// ones, moved to the moment it plays at. They are shown through a lens
// (`EditingProject.subscript(musicIn:)`): the project read through it has
// Main's Music layers copied into the open timeline, and writing it back
// puts what changed on them into Main.

/// Where a timeline is reached through the clips playing it: the timeline
/// nothing else plays (or Main), then each clip gone into from there.
struct MusicPath: Hashable {
    var root: UUID
    var clips: [UUID]
}

/// A timeline as it is open: which, and through which of the clips that
/// play it, for one used in several places. Nil, or a path that is gone,
/// is its first use in Main.
struct MusicView: Hashable {
    var timelineID: UUID
    var path: MusicPath?
}

/// One of the places a timeline is played from.
struct MusicUse: Equatable {
    var path: MusicPath
    /// When its clip starts, in the time of the path's root.
    var start: CMTime
    /// Added to Main's time to give the timeline's.
    var offset: CMTime
}

/// How Main's music lies along another timeline.
struct MusicPlacement: Equatable {
    enum Role {
        /// Played by no other timeline, such as an alternate cut: it has
        /// the music as Main does, from zero.
        case free
        /// Nested in another timeline, which its music lines up with.
        case contained
        /// Main is nested in it, and brings the music.
        case holdsMain
    }

    var role: Role
    /// Added to Main's time to give the timeline's.
    var offset: CMTime
}

/// Marks a layer that is Main's, shown in another timeline through the
/// lens. Never saved: a project outside the lens has none.
struct SharedMusic: Equatable {
    /// Added to Main's time to give the timeline's. Where Main starts,
    /// too, so the earliest a clip on the layer can, before zero or not.
    var offset: CMTime
    /// Whether the timeline lasts as long as the music, as Main does, and
    /// its footage is tied to it. Footage in a nested timeline is carried
    /// by the clip that plays it instead.
    var actsAsMain: Bool
    /// False where the music is heard through Main, nested there.
    var isHeard: Bool
}

extension TimelineLayer {
    /// The earliest a clip on the layer can start.
    var earliestStart: CMTime { shared?.offset ?? .zero }
}

extension Timeline {
    /// Whether clips in it can be tied to the music it shows. A pattern
    /// shows none.
    var tiesFootageToMusic: Bool { !isPattern && !layers.contains { $0.shared?.actsAsMain == false } }

    fileprivate mutating func replaceMusicLayers(with music: [TimelineLayer]) {
        var rest = music[...]
        var result: [TimelineLayer] = []
        var end: Int?
        for layer in layers {
            guard layer.kind == .music else {
                result.append(layer)
                continue
            }
            if let next = rest.popFirst() { result.append(next) }
            end = result.count
        }
        result.insert(contentsOf: rest, at: end ?? result.count)
        layers = result
    }
}

// MARK: - Where the music lies

extension EditingProject {
    /// Every place `timelineID` is played from, those in Main first, each
    /// in order of time. Empty for one no other timeline plays.
    func musicUses(of timelineID: UUID) -> [MusicUse] {
        guard timelineID != rootTimelineID else { return [] }
        var visiting: Set<UUID> = []
        return unsortedUses(of: timelineID, visiting: &visiting).sorted { a, b in
            let (aIsMain, bIsMain) = (a.path.root == rootTimelineID, b.path.root == rootTimelineID)
            return aIsMain == bIsMain ? a.start < b.start : aIsMain
        }
    }

    private func unsortedUses(of timelineID: UUID, visiting: inout Set<UUID>) -> [MusicUse] {
        // A cycle, as only a hand edit makes, stops here.
        guard visiting.insert(timelineID).inserted else { return [] }
        defer { visiting.remove(timelineID) }
        var uses: [MusicUse] = []
        for parent in timelines {
            // A nested timeline's detached sound plays beside its picture.
            let clips = parent.layers.flatMap { layer in
                layer.clips.filter { $0.source == .timeline(timelineID) && $0.streams != .audio }
            }
            guard !clips.isEmpty else { continue }
            var outer = parent.id == rootTimelineID ? [] : unsortedUses(of: parent.id, visiting: &visiting)
            if outer.isEmpty {
                outer = [MusicUse(path: MusicPath(root: parent.id, clips: []), start: .zero, offset: mainOffset(in: parent.id) ?? .zero)]
            }
            for clip in clips {
                let shift = CMTimeSubtract(clip.startOffset, clip.trimStart)
                for use in outer {
                    // Where the parent's zero is in the root's time.
                    let parentZero = CMTimeSubtract(mainOffset(in: use.path.root) ?? .zero, use.offset)
                    uses.append(MusicUse(
                        path: MusicPath(root: use.path.root, clips: use.path.clips + [clip.id]),
                        start: CMTimeAdd(parentZero, clip.startOffset), offset: CMTimeSubtract(use.offset, shift)
                    ))
                    // Nested many times over many levels, the first are enough.
                    if uses.count >= 200 { return uses }
                }
            }
        }
        return uses
    }

    /// Where Main starts in a timeline it is nested in, however deep; nil
    /// when it isn't, and for Main.
    private func mainOffset(in timelineID: UUID) -> CMTime? {
        var visited: Set<UUID> = [rootTimelineID]
        return mainOffset(in: timelineID, visited: &visited)
    }

    private func mainOffset(in timelineID: UUID, visited: inout Set<UUID>) -> CMTime? {
        guard visited.insert(timelineID).inserted, let timeline = timeline(id: timelineID) else { return nil }
        for layer in timeline.layers {
            for clip in layer.clips {
                guard case .timeline(let nestedID) = clip.source else { continue }
                let shift = CMTimeSubtract(clip.startOffset, clip.trimStart)
                if nestedID == rootTimelineID { return shift }
                if let inner = mainOffset(in: nestedID, visited: &visited) { return CMTimeAdd(shift, inner) }
            }
        }
        return nil
    }

    /// How Main's music lies along the timeline of `view`; nil for Main.
    func musicPlacement(in view: MusicView) -> MusicPlacement? {
        guard view.timelineID != rootTimelineID, timeline(id: view.timelineID) != nil else { return nil }
        if let offset = mainOffset(in: view.timelineID) { return MusicPlacement(role: .holdsMain, offset: offset) }
        let uses = musicUses(of: view.timelineID)
        guard let use = uses.first(where: { $0.path == view.path }) ?? uses.first else {
            return MusicPlacement(role: .free, offset: .zero)
        }
        return MusicPlacement(role: .contained, offset: use.offset)
    }

    /// Main's Music layers as the timeline of `view` has them; none in Main.
    func sharedMusicLayers(in view: MusicView) -> [TimelineLayer] {
        // Where it lies takes a search; with no music there is no need.
        guard hasProjectMusic, let placement = musicPlacement(in: view) else { return [] }
        return sharedMusicLayers(at: placement)
    }

    private var hasProjectMusic: Bool {
        timeline(id: rootTimelineID)?.layers.contains { $0.kind == .music } ?? false
    }

    private func sharedMusicLayers(at placement: MusicPlacement) -> [TimelineLayer] {
        (timeline(id: rootTimelineID)?.layers ?? []).filter { $0.kind == .music }.map { layer in
            var shown = layer.shifted(by: placement.offset)
            shown.shared = SharedMusic(
                offset: placement.offset, actsAsMain: placement.role == .free, isHeard: placement.role != .holdsMain
            )
            return shown
        }
    }
}

private extension AnimatedValue {
    func shiftedIfAnimated(by delta: CMTime) -> AnimatedValue {
        isAnimated ? shifted(by: delta) : self
    }
}

private extension TimelineLayer {
    /// The layer with all that is in its timeline's time `delta` later.
    func shifted(by delta: CMTime) -> TimelineLayer {
        guard delta != .zero else { return self }
        var layer = self
        for index in layer.clips.indices {
            layer.clips[index].startOffset = CMTimeAdd(layer.clips[index].startOffset, delta)
        }
        layer.volume = layer.volume.shiftedIfAnimated(by: delta)
        layer.pan = layer.pan.shiftedIfAnimated(by: delta)
        for e in layer.audioEffects.indices {
            for c in layer.audioEffects[e].controls.indices {
                layer.audioEffects[e].controls[c].number = layer.audioEffects[e].controls[c].number.shiftedIfAnimated(by: delta)
            }
        }
        return layer
    }

    /// The layer, edited in another timeline, put back in Main's time.
    /// What wasn't edited since it was `shown` there is taken from
    /// `original`, the layer in Main, rather than shifted there and back,
    /// so its times are saved as they were.
    func restored(shown: TimelineLayer?, original: TimelineLayer?, offset: CMTime) -> TimelineLayer {
        if let shown, let original, shown == self { return original }
        var layer = shifted(by: CMTimeSubtract(.zero, offset))
        layer.shared = nil
        for index in layer.clips.indices {
            let id = layer.clips[index].id
            if let before = shown?.clips.first(id: id), let kept = original?.clips.first(id: id),
               before.startOffset == clips[index].startOffset {
                layer.clips[index].startOffset = kept.startOffset
            }
            layer.clips[index].startOffset = CMTimeMaximum(.zero, layer.clips[index].startOffset)
        }
        if let shown, let original {
            if shown.volume == volume { layer.volume = original.volume }
            if shown.pan == pan { layer.pan = original.pan }
            if shown.audioEffects == audioEffects { layer.audioEffects = original.audioEffects }
        }
        return layer
    }
}

// MARK: - The lens

extension EditingProject {
    /// The project as the editor open on a timeline shows and edits it:
    /// with Main's Music layers in that timeline too, where they play.
    /// Written back, what changed on them, and any Music layer added, goes
    /// to Main, so every timeline has it. On Main it is the project itself,
    /// and on a pattern, which repeats wherever it is placed and so lies
    /// along no one part of a song.
    subscript(musicIn view: MusicView) -> EditingProject {
        get { isPattern(view) ? self : showingMusic(in: view) }
        set { if isPattern(view) { self = newValue } else { storeMusic(of: newValue, shownIn: view) } }
    }

    private func isPattern(_ view: MusicView) -> Bool { timeline(id: view.timelineID)?.isPattern == true }

    private func showingMusic(in view: MusicView) -> EditingProject {
        guard hasProjectMusic, let placement = musicPlacement(in: view), let main = timeline(id: rootTimelineID),
              let index = timelines.firstIndex(id: view.timelineID)
        else { return self }
        var shown = self
        shown.timelines[index].layers += sharedMusicLayers(at: placement)
        // What views tell apart by its stamp (`EditStamp`) is stamped for
        // all it is made from: the timeline, Main, and where the music lies.
        func stamp(_ parts: [UInt64]) -> UInt64 {
            guard !parts.contains(0) else { return 0 }
            var hasher = Hasher()
            hasher.combine(parts)
            hasher.combine(view.timelineID)
            hasher.combine(placement.role)
            hasher.combine(placement.offset.seconds)
            // Apart from the numbers edits are given, which count up from 1.
            return UInt64(bitPattern: Int64(hasher.finalize())) | 1 << 63
        }
        shown.timelines[index].version = stamp([timelines[index].version, main.version])
        shown.editCount = stamp([editCount])
        return shown
    }

    private mutating func storeMusic(of edited: EditingProject, shownIn view: MusicView) {
        guard edited.id == id, edited.rootTimelineID == rootTimelineID, let placement = musicPlacement(in: view),
              let index = edited.timelines.firstIndex(id: view.timelineID),
              let mainIndex = edited.timelines.firstIndex(id: rootTimelineID)
        else {
            self = edited
            return
        }
        let shown = sharedMusicLayers(at: placement)
        let originals = timeline(id: rootTimelineID)?.layers ?? []
        let music = edited.timelines[index].layers.filter { $0.kind == .music }
        var result = edited
        result.timelines[index].layers.removeAll { $0.kind == .music }
        result.timelines[index].version = timeline(id: view.timelineID)?.version ?? 0
        result.editCount = editCount
        if music != shown {
            result.timelines[mainIndex].replaceMusicLayers(with: music.map { layer in
                layer.restored(shown: shown.first(id: layer.id), original: originals.first(id: layer.id), offset: placement.offset)
            })
        }
        self = result
    }

    /// Puts Music layers another timeline was given outside the lens, as a
    /// script can, into Main, where they play. Returns whether there were
    /// any.
    @discardableResult
    mutating func gatherMusic() -> Bool {
        let holders = timelines.filter { timeline in
            timeline.id != rootTimelineID && timeline.layers.contains { $0.kind == .music }
        }
        for timeline in holders {
            let view = MusicView(timelineID: timeline.id)
            // Read through the lens and written back, they go to Main: a
            // pattern's too, which the editor shows without it.
            storeMusic(of: showingMusic(in: view), shownIn: view)
        }
        return !holders.isEmpty
    }
}

// MARK: - What effects hear

extension EditingProject {
    /// `timeline` with the project's music where its first use has it, for
    /// an effect that listens to a layer or clip. The same however the
    /// timeline was opened, so what is drawn never depends on that.
    func withProjectMusic(_ timeline: Timeline) -> Timeline {
        guard timeline.id != rootTimelineID else { return timeline }
        var heard = timeline
        heard.layers.removeAll { $0.shared != nil }
        heard.layers += sharedMusicLayers(in: MusicView(timelineID: timeline.id))
        return heard
    }

    /// The timeline's whole mix, for an effect that listens to it: with
    /// the project's music where it acts as Main does, and only sound of
    /// its own when nested.
    func heardMix(of timeline: Timeline) -> Timeline {
        var heard = withProjectMusic(timeline)
        heard.layers.removeAll { $0.shared?.actsAsMain == false }
        return heard
    }

    /// The Sound or Music layer an effect in `timeline` follows.
    func followedLayer(_ layerID: UUID, in timeline: Timeline) -> TimelineLayer? {
        if let own = timeline.layer(id: layerID), own.shared == nil { return own }
        return withProjectMusic(timeline).layer(id: layerID)
    }
}
