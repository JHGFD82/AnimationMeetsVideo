import CoreMedia
import Foundation

// Clips attached to the music: footage follows the song it was cut to, so
// moving the song moves the footage with it (see docs/motion-designer.md,
// "Clips attached to the music").

/// Where a clip, or a section, is tied to a song: one of the clip's frames,
/// and the moment of the song it plays on.
struct MusicAttachment: Equatable {
    /// The song's clip on a Music layer of the same timeline. Cutting the
    /// song gives its pieces new IDs, so this is where to look first; the
    /// piece of the same asset holding `songTime` is the fallback.
    var songClipID: UUID
    var assetID: UUID
    /// The moment of the song, in the song clip's source time.
    var songTime: CMTime
    /// The frame of the clip, in its source time, that plays at `songTime`,
    /// when the person chose one; nil for the clip's first frame. A
    /// section's is a time from its start, where the song begins inside it;
    /// nil for its start.
    var frame: CMTime?
}

extension TimelineClip {
    /// Whether the clip is tied to a moment of the music now, and so stays
    /// there when something is put on its layer (`EditingProject.insertion`).
    var isHeldByMusic: Bool { followsMusic && music != nil }

    /// The frame that ties the clip to the music: `chosen` while the clip
    /// still plays it, else the first frame it plays (the end of its trim
    /// when it plays backwards).
    func musicFrame(_ chosen: CMTime?) -> CMTime {
        if let chosen, chosen >= trimStart, chosen <= trimEnd { return chosen }
        return isReversed ? trimEnd : trimStart
    }

    /// Whether the clip sits differently than `other`: moved, trimmed,
    /// slipped or retimed.
    func isPlacedDifferently(than other: TimelineClip) -> Bool {
        startOffset != other.startOffset || trimStart != other.trimStart || trimEnd != other.trimEnd
            || time.speed != other.time.speed || loop != other.loop
    }
}

extension Timeline {
    /// The song playing at `time`: the clip there on the first Music layer
    /// that has one, else the second, and so on.
    func song(at time: CMTime) -> TimelineClip? {
        for layer in layers where layer.kind == .music {
            if let clip = layer.clips.first(where: { $0.startOffset <= time && time < $0.endOffset }), case .media = clip.source {
                return clip
            }
        }
        return nil
    }

    /// The song clip with this ID on a Music layer.
    func songClip(id: UUID) -> TimelineClip? {
        for layer in layers where layer.kind == .music {
            if let clip = layer.clips.first(id: id) { return clip }
        }
        return nil
    }

    /// The song an attachment follows: its clip, else the piece of the same
    /// asset holding its moment, the one nearest `time` if the song is
    /// placed more than once. Nil once the song is gone.
    func song(following attachment: MusicAttachment, near time: CMTime) -> TimelineClip? {
        if let clip = songClip(id: attachment.songClipID) { return clip }
        let pieces = layers.filter { $0.kind == .music }.flatMap(\.clips).filter { clip in
            clip.source == .media(attachment.assetID) && clip.trimStart <= attachment.songTime && attachment.songTime <= clip.trimEnd
        }
        return pieces.min { a, b in
            let toA = CMTimeAbsoluteValue(CMTimeSubtract(a.timelineTime(forSourceTime: attachment.songTime), time))
            let toB = CMTimeAbsoluteValue(CMTimeSubtract(b.timelineTime(forSourceTime: attachment.songTime), time))
            return toA < toB
        }
    }

    /// Ties `clip` to the song under its frame `chosen` (its first frame
    /// for nil), or nil when no song plays there.
    func musicAttachment(for clip: TimelineClip, frame chosen: CMTime?) -> MusicAttachment? {
        let frame = clip.musicFrame(chosen)
        let time = clip.timelineTime(forSourceTime: frame)
        guard let song = song(at: time), case .media(let assetID) = song.source else { return nil }
        return MusicAttachment(
            songClipID: song.id, assetID: assetID, songTime: song.sourceTime(atTimelineTime: time),
            frame: chosen == frame ? chosen : nil
        )
    }

    /// Whether the timeline has sections, all of them following the music.
    var allSectionsFollowMusic: Bool { !sections.isEmpty && sections.allSatisfy(\.followsMusic) }

    /// Ties `section` to the song playing at its start, or where none does
    /// to the first that begins in it (an intro often starts before the
    /// music); nil when no song plays in it.
    func musicAttachment(for section: TimelineSection) -> MusicAttachment? {
        let begins = layers.filter { $0.kind == .music }.flatMap(\.clips).map(\.startOffset)
            .filter { $0 > section.start && $0 < section.end }.sorted()
        for time in [section.start] + begins {
            guard let song = song(at: time), case .media(let assetID) = song.source else { continue }
            return MusicAttachment(
                songClipID: song.id, assetID: assetID, songTime: song.sourceTime(atTimelineTime: time),
                frame: time == section.start ? nil : CMTimeSubtract(time, section.start)
            )
        }
        return nil
    }

    /// The timeline's sections brought along with the music, `old` being the
    /// timeline just before the edit. As for clips: one whose song moved,
    /// and which didn't change itself, moves with it; any other is tied to
    /// the song where it now is. Sections in the way make room
    /// (`makingRoom(for:among:)`).
    func sectionsFollowingMusic(from old: Timeline?) -> [TimelineSection] {
        guard sections.contains(where: { $0.followsMusic || $0.music != nil }) else { return sections }
        var result = sections
        var followers: Set<UUID> = []
        // How far each song took the first of its sections. The rest go as
        // far, so that sections that met still do: rounded to frames each on
        // its own, they could part or overlap by one.
        var shifts: [UUID: CMTime] = [:]
        for s in result.indices {
            var section = result[s]
            defer { result[s] = section }
            guard section.followsMusic else {
                section.music = nil
                continue
            }
            guard let before = old?.sections.first(id: section.id), before.start == section.start, before.end == section.end,
                  let attachment = section.music, let song = song(following: attachment, near: section.start)
            else {
                section.music = musicAttachment(for: section)
                continue
            }
            section.music?.songClipID = song.id
            let now = song.timelineTime(forSourceTime: attachment.songTime)
            guard let was = old?.songClip(id: attachment.songClipID)?.timelineTime(forSourceTime: attachment.songTime), was != now
            else { continue }
            var shift = CMTimeSubtract(frameAligned(CMTimeSubtract(now, attachment.frame ?? .zero), .nearest), section.start)
            if let first = shifts[song.id], CMTimeAbsoluteValue(CMTimeSubtract(first, shift)) <= frameDuration {
                shift = first
            } else {
                shifts[song.id] = shift
            }
            section.start = CMTimeAdd(section.start, shift)
            section.end = CMTimeAdd(section.end, shift)
            followers.insert(section.id)
        }
        guard !followers.isEmpty else { return result }
        let placed = makingRoom(for: followers, among: result)
        // One cut short at its start is tied again from where it starts now.
        let moved = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0.start) })
        return placed.map { section in
            guard section.followsMusic, moved[section.id] != section.start else { return section }
            var tied = section
            tied.music = musicAttachment(for: section)
            return tied
        }
    }
}

extension EditingProject {
    /// Brings the clips attached to the music along after an edit, judged
    /// against the project as it was just before (`old`). On every layer but
    /// Music layers:
    ///
    /// - A clip whose song moved, and which didn't move itself, moves to
    ///   play its frame on the song's moment again. Footage in its way on
    ///   its layer is pushed later.
    /// - A clip that is new, or moved, trimmed, slipped or retimed itself,
    ///   is attached again where it now sits, as is footage pushed aside.
    /// - A clip with no song under it waits unattached until one is put
    ///   there; one set not to follow the music never attaches.
    ///
    /// Sections set to follow the music go with it too
    /// (`Timeline.sectionsFollowingMusic(from:)`).
    ///
    /// Returns whether anything changed. Run it after edits only, not after
    /// undo, whose snapshots are already as they should be.
    @discardableResult
    mutating func followMusic(from old: EditingProject) -> Bool {
        var changed = false
        for t in timelines.indices {
            let id = timelines[t].id
            let view = MusicView(timelineID: id)
            // A timeline nothing plays follows Main's music from zero. One
            // nested in another is carried by the clip that plays it.
            let isFree = musicPlacement(in: view)?.role == .free
            var followed = followingMusic(
                isFree ? self[musicIn: view].timelines[t] : timelines[t],
                from: isFree ? old[musicIn: view].timeline(id: id) : old.timeline(id: id)
            )
            followed.layers.removeAll { $0.shared != nil }
            followed.version = timelines[t].version
            if followed != timelines[t] {
                timelines[t] = followed
                changed = true
            }
        }
        return changed
    }

    /// This project with the clips an edit placed attached to the music
    /// where they now sit, which is all `followMusic(from:)` has to do
    /// after most edits; nil when it has nothing to do, or would move a
    /// clip or a section too. For an edit to carry with it, so that the editor isn't
    /// brought up to date once for the edit and again for this (F187 in
    /// docs/code-review-notes.md). `followMusic` still runs after the edit,
    /// and finds nothing more to change.
    func reattachedToMusic(from old: EditingProject) -> EditingProject? {
        var followed = self
        guard followed.followMusic(from: old) else { return nil }
        for (timeline, before) in zip(followed.timelines, timelines) {
            guard timeline.sections.elementsEqual(before.sections, by: { $0.id == $1.id && $0.start == $1.start && $0.end == $1.end })
            else { return nil }
            for (layer, layerBefore) in zip(timeline.layers, before.layers)
            where !layer.clips.elementsEqual(layerBefore.clips, by: { $0.id == $1.id && $0.startOffset == $1.startOffset }) {
                return nil
            }
        }
        return followed
    }

    private func followingMusic(_ timeline: Timeline, from old: Timeline?) -> Timeline {
        var result = timeline
        var previous: [UUID: TimelineClip] = [:]
        for layer in old?.layers ?? [] where layer.kind != .music {
            for clip in layer.clips { previous[clip.id] = clip }
        }

        for l in result.layers.indices where result.layers[l].kind != .music {
            var followers: Set<UUID> = []
            for c in result.layers[l].clips.indices {
                var clip = result.layers[l].clips[c]
                defer { result.layers[l].clips[c] = clip }
                guard clip.followsMusic else {
                    clip.music = nil
                    continue
                }
                guard let before = previous[clip.id], !clip.isPlacedDifferently(than: before), let attachment = clip.music,
                      let song = timeline.song(following: attachment, near: clip.startOffset)
                else {
                    clip.music = timeline.musicAttachment(for: clip, frame: clip.music?.frame)
                    continue
                }
                clip.music?.songClipID = song.id
                let now = song.timelineTime(forSourceTime: attachment.songTime)
                guard let was = old?.songClip(id: attachment.songClipID)?.timelineTime(forSourceTime: attachment.songTime),
                      was != now
                else { continue }
                let frameAt = clip.timelineTime(forSourceTime: clip.musicFrame(attachment.frame))
                let start = CMTimeMaximum(.zero, CMTimeAdd(clip.startOffset, CMTimeSubtract(now, frameAt)))
                clip.startOffset = timeline.placementTime(start, .nearest, frameLocked: isFrameLocked(clip))
                followers.insert(clip.id)
            }
            if !followers.isEmpty {
                result.layers[l].clips = makingRoom(for: followers, among: result.layers[l].clips, in: result)
            }
        }
        result.sections = timeline.sectionsFollowingMusic(from: old)
        return result
    }

    /// The clips of a layer with `followers` (those that followed their
    /// songs, or were moved together, with those that hold still) kept where they are, and the rest
    /// pushed later, in order, past any they would overlap. Pushed clips
    /// are attached again where they land.
    func makingRoom(for followers: Set<UUID>, among clips: [TimelineClip], in timeline: Timeline) -> [TimelineClip] {
        var placed = clips.filter { followers.contains($0.id) }
        for var clip in clips.filter({ !followers.contains($0.id) }).sorted(by: { $0.startOffset < $1.startOffset }) {
            let start = clip.startOffset
            while let blocker = placed.first(where: { clip.startOffset < $0.endOffset && $0.startOffset < clip.endOffset }) {
                clip.startOffset = timeline.placementTime(blocker.endOffset, .up, frameLocked: isFrameLocked(clip))
            }
            if clip.startOffset != start, clip.followsMusic {
                clip.music = timeline.musicAttachment(for: clip, frame: clip.music?.frame)
            }
            placed.append(clip)
        }
        return placed.sorted { $0.startOffset < $1.startOffset }
    }

    /// Ties a clip to the music at a time inside it, such as the playhead:
    /// the frame playing there plays on the song's moment there. It follows
    /// the music from then on, if it didn't. Nothing happens outside the clip.
    mutating func attachToMusic(_ clipID: UUID, in timelineID: UUID, at time: CMTime) {
        guard let timeline = timeline(id: timelineID),
              let clip = timeline.layers.flatMap(\.clips).first(id: clipID),
              clip.startOffset <= time, time <= clip.endOffset
        else { return }
        let frame = clip.sourceTime(atTimelineTime: time)
        editClip(clipID, in: timelineID) {
            $0.followsMusic = true
            $0.music = timeline.musicAttachment(for: clip, frame: frame)
        }
    }
}

extension Timeline {
    /// The stretches of a Music layer's clip where it is the song (see
    /// `song(at:)`): all of it but where a clip on a Music layer above
    /// plays.
    func songStretches(of clip: TimelineClip, onLayer layerID: UUID) -> [CMTimeRange] {
        var stretches = [CMTimeRange(start: clip.startOffset, end: clip.endOffset)]
        for layer in layers where layer.kind == .music {
            if layer.id == layerID { break }
            for above in layer.clips {
                guard case .media = above.source else { continue }
                let cut = CMTimeRange(start: above.startOffset, end: above.endOffset)
                stretches = stretches.flatMap { stretch -> [CMTimeRange] in
                    guard cut.start < stretch.end, stretch.start < cut.end else { return [stretch] }
                    var left: [CMTimeRange] = []
                    if stretch.start < cut.start { left.append(CMTimeRange(start: stretch.start, end: cut.start)) }
                    if cut.end < stretch.end { left.append(CMTimeRange(start: cut.end, end: stretch.end)) }
                    return left
                }
            }
        }
        return stretches
    }
}

extension EditingProject {
    /// The beats of the music a timeline's footage is cut to: at each
    /// moment, those of the song playing then (`Timeline.song(at:)`), so a
    /// song on a lower Music layer counts only where none above plays.
    func musicBeats(in timeline: Timeline, tracks: [UUID: BeatTrack]) -> [BeatMarker] {
        var beats: [BeatMarker] = []
        for layer in timeline.layers where layer.kind == .music {
            let songs = Set(layer.clips.map(\.id))
            for beat in beatMarkers(in: layer, tracks: tracks) {
                if let song = timeline.song(at: beat.time), songs.contains(song.id) { beats.append(beat) }
            }
        }
        return beats.sorted { CMTimeCompare($0.time, $1.time) < 0 }
    }
}
