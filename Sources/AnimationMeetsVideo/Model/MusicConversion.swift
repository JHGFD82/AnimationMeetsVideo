import CoreMedia
import Foundation

// Opening projects from when each timeline had Music layers of its own
// (see docs/project-music.md, "Projects from before").

/// What became of the music of timelines other than Main.
struct MusicConversion: Equatable {
    /// Timelines whose song Main already plays at the same moment, so
    /// their own was taken out.
    var matched: [String] = []
    /// The timeline whose music went to Main, which had none.
    var moved: [String] = []
    /// Timelines whose music is on Sound layers now.
    var madeSound: [String] = []

    var isEmpty: Bool { matched.isEmpty && moved.isEmpty && madeSound.isEmpty }

    /// What to tell the person, a sentence for each.
    var summary: String {
        func names(_ names: [String]) -> String {
            names.map { "\u{201C}\($0)\u{201D}" }.formatted(.list(type: .and))
        }
        var lines = ["Music now belongs to the whole project: Main\u{2019}s Music layers show and play in every timeline."]
        if !moved.isEmpty { lines.append("The music in \(names(moved)) moved to Main.") }
        if !matched.isEmpty { lines.append("\(names(matched)) had the same song at the same moment as Main, so the second copy was taken out.") }
        if !madeSound.isEmpty { lines.append("Other music in \(names(madeSound)) is on Sound layers there now, and plays along with Main\u{2019}s.") }
        return lines.joined(separator: "\n\n")
    }
}

extension EditingProject {
    /// Leaves Main the only timeline with Music layers. Another timeline's
    /// song is taken out where Main plays the same one at the same moment;
    /// with no music in Main, the music of the one timeline that has any
    /// goes there; and the rest goes on Sound layers, so none is lost.
    mutating func convertMusicToProject() -> MusicConversion {
        var conversion = MusicConversion()
        // Empty ones hold nothing to keep.
        for t in timelines.indices where timelines[t].id != rootTimelineID {
            timelines[t].layers.removeAll { $0.kind == .music && $0.clips.isEmpty }
        }
        let holders = timelines.filter { timeline in
            timeline.id != rootTimelineID && timeline.layers.contains { $0.kind == .music }
        }
        guard !holders.isEmpty, let main = timeline(id: rootTimelineID) else { return conversion }
        let mainSongs = main.layers.filter { $0.kind == .music }
        if mainSongs.allSatisfy(\.clips.isEmpty), holders.count == 1, moveMusicToMain(from: holders[0]) {
            conversion.moved.append(holders[0].name)
            return conversion
        }
        for holder in holders {
            guard let t = timelines.firstIndex(id: holder.id) else { continue }
            // Nested more than once, its song plays at several moments.
            let matches = musicUses(of: holder.id).count <= 1
            let offset = musicPlacement(in: MusicView(timelineID: holder.id))?.offset ?? .zero
            var sameAsMain: [UUID: UUID] = [:]
            var took = false, kept = false
            for layer in holder.layers where layer.kind == .music {
                var rest: [TimelineClip] = []
                var match: UUID?
                for clip in layer.clips {
                    let found = matches ? mainSongs.compactMap { songs in
                        songs.clips.first { soundIsHeard($0) && $0.plays(allOf: clip, offset: offset) }.map { (layer: songs.id, clip: $0.id) }
                    }.first : nil
                    guard let found else {
                        rest.append(clip)
                        continue
                    }
                    sameAsMain[clip.id] = found.clip
                    match = found.layer
                }
                if rest.count < layer.clips.count { took = true }
                guard let l = timelines[t].layers.firstIndex(id: layer.id) else { continue }
                if rest.isEmpty {
                    sameAsMain[layer.id] = match
                    timelines[t].layers.remove(at: l)
                } else {
                    kept = true
                    timelines[t].layers[l].kind = .sound
                    timelines[t].layers[l].clips = rest
                }
            }
            timelines[t].listen(to: sameAsMain)
            if took { conversion.matched.append(holder.name) }
            if kept { conversion.madeSound.append(holder.name) }
        }
        return conversion
    }

    /// Moves a timeline's music to Main where it is heard there the same:
    /// from a timeline nothing plays, or one Main plays once, plainly.
    /// Only the part Main played goes. False when it can't.
    private mutating func moveMusicToMain(from holder: Timeline) -> Bool {
        guard let m = timelines.firstIndex(id: rootTimelineID), let t = timelines.firstIndex(id: holder.id),
              let placement = musicPlacement(in: MusicView(timelineID: holder.id))
        else { return false }
        var music = holder.layers.filter { $0.kind == .music }
        switch placement.role {
        case .free:
            break
        case .holdsMain:
            return false
        case .contained:
            let uses = musicUses(of: holder.id)
            guard uses.count == 1, uses[0].path.root == rootTimelineID, uses[0].path.clips.count == 1,
                  let (clip, layer) = clipAndLayer(uses[0].path.clips[0], in: rootTimelineID),
                  clip.streams == .videoAndAudio, layer.plays(clip), soundIsHeard(clip), clip.volume == AnimatedValue(0.0), clip.pan == AnimatedValue(0.0),
                  clip.audioEffects.isEmpty, clip.transitionIn == nil, clip.transitionOut == nil
            else { return false }
            for l in music.indices {
                var played: [TimelineClip] = []
                for song in music[l].clips where song.startOffset < clip.trimEnd && clip.trimStart < song.endOffset {
                    guard let part = song.part(from: clip.trimStart, to: clip.trimEnd) else { return false }
                    played.append(part)
                }
                music[l].clips = played
            }
            music.removeAll(where: \.clips.isEmpty)
            // None of it was heard in Main: kept where it is, as Sound.
            guard !music.isEmpty else { return false }
        }
        // Main's own are empty. Through the lens, the holder's go to Main's
        // time and take their place.
        timelines[m].layers.removeAll { $0.kind == .music }
        timelines[t].layers.removeAll { $0.kind == .music }
        timelines[t].layers += music
        gatherMusic()
        return true
    }
}

private extension TimelineClip {
    /// Whether this song, in Main, plays all `other` does at the same
    /// moments, give or take less than is heard as an echo.
    func plays(allOf other: TimelineClip, offset: CMTime) -> Bool {
        guard case .media = source, source == other.source, isReversed == other.isReversed, time.speed == other.time.speed, !time.speed.isAnimated else { return false }
        func isNear(_ a: CMTime, _ b: CMTime) -> Bool { abs(CMTimeSubtract(a, b).seconds) < 0.02 }
        return isNear(CMTimeAdd(timelineTime(forSourceTime: other.trimStart), offset), other.timelineTime(forSourceTime: other.trimStart))
            && trimStart.seconds < other.trimStart.seconds + 0.1 && trimEnd.seconds > other.trimEnd.seconds - 0.1
    }

    /// The part of the clip playing between two times of its timeline; nil
    /// when that would cut a retimed clip.
    func part(from start: CMTime, to end: CMTime) -> TimelineClip? {
        guard startOffset < start || endOffset > end else { return self }
        guard !isRetimed, !isReversed else { return nil }
        var part = self
        if startOffset < start {
            part.trimStart = CMTimeAdd(trimStart, CMTimeSubtract(start, startOffset))
            part.startOffset = start
            part.transitionIn = nil
        }
        if endOffset > end {
            part.trimEnd = CMTimeSubtract(trimEnd, CMTimeSubtract(endOffset, end))
            part.transitionOut = nil
        }
        return part
    }
}

private extension Timeline {
    /// Has effects that listen to a layer or clip listen to another.
    mutating func listen(to replacements: [UUID: UUID]) {
        guard !replacements.isEmpty else { return }
        func replaced(_ source: AudioKeysSource?) -> AudioKeysSource? {
            switch source {
            case .layer(let id)?: .layer(replacements[id] ?? id)
            case .clip(let id)?: .clip(replacements[id] ?? id)
            case .mix?, nil: source
            }
        }
        for l in layers.indices {
            for c in layers[l].clips.indices {
                for e in layers[l].clips[c].effects.indices {
                    var effect = layers[l].clips[c].effects[e]
                    effect.listensTo = replaced(effect.listensTo)
                    if var setup = effect.keyframing {
                        setup.audioSource = replaced(setup.audioSource)
                        setup.beatLayer = setup.beatLayer.map { replacements[$0] ?? $0 }
                        effect.keyframing = setup
                    }
                    layers[l].clips[c].effects[e] = effect
                }
            }
        }
    }
}
