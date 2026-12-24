import Foundation

extension EditingProject {
    /// The names of the media a timeline plays whose files aren't there, in
    /// the order first met, those of its effects' inputs, its matte wipes'
    /// mattes and the timelines nested in it included: what its export
    /// would stop at (`CompositionError.missingMedia`). Clips that are off
    /// are skipped, as they draw nothing.
    func missingMedia(in timelineID: UUID) -> [String] {
        mediaRead(in: timelineID).all.filter { media in
            media.url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? false
        }.map(\.name)
    }

    /// The name of the first video a matte wipe in a timeline reads its map
    /// from that `mattes` has no map of, as its file couldn't be read: the
    /// wipe would be drawn with noise in its place.
    func unreadMatte(in timelineID: UUID, mattes: MatteMapSet) -> String? {
        mediaRead(in: timelineID).mattes.first { mattes.images[$0.id] == nil }?.name
    }

    /// The media a timeline reads, each once, in the order first met; and
    /// those of them its matte wipes read their maps from.
    private func mediaRead(in timelineID: UUID) -> (all: [MediaClip], mattes: [MediaClip]) {
        var all: [MediaClip] = [], mattes: [MediaClip] = []
        var seen = Set<UUID>(), seenMattes = Set<UUID>()
        var visited = Set<UUID>()
        func look(for mediaID: UUID) {
            guard seen.insert(mediaID).inserted, let media = mediaClip(id: mediaID) else { return }
            all.append(media)
        }
        func lookForMattes(of clip: TimelineClip) {
            // A sound's fade reads no map, whatever its kind.
            guard playsVideo(clip) else { return }
            for id in clip.transitions.compactMap(\.transition.matteAsset) {
                look(for: id)
                if seenMattes.insert(id).inserted, let media = mediaClip(id: id) { mattes.append(media) }
            }
        }
        func visit(_ id: UUID) {
            guard visited.insert(id).inserted, let timeline = timeline(id: id) else { return }
            for layer in timeline.layers {
                for clip in layer.clips where layer.plays(clip) {
                    for effect in clip.effects where effect.enabled && effect.kind.takesInput {
                        switch effect.input?.source {
                        case .asset(let mediaID): look(for: mediaID)
                        case .timeline(let nested): visit(nested)
                        case nil: continue
                        }
                    }
                    lookForMattes(of: clip)
                    switch clip.source {
                    case .timeline(let nested):
                        visit(nested)
                    case .media(let mediaID):
                        look(for: mediaID)
                    default:
                        continue
                    }
                }
            }
        }
        visit(timelineID)
        return (all, mattes)
    }
}

/// What an export would stop at before writing anything, checked before it
/// spends anything: a font or a media file missing. The build checks them
/// too, but a movie first makes its clips' ProRes copies and its Subject
/// Mask mattes, which can take minutes, so a missing file was found only
/// after them (code-review-notes.md, F177).
enum ExportPreflight {
    /// Throws the error the export of `timelineID` would end with: a
    /// missing font first, as the build checks, then a missing file.
    static func check(_ project: EditingProject, timelineID: UUID) throws {
        if let font = project.missingFonts(in: timelineID).first { throw CompositionError.missingFont(font) }
        if let media = project.missingMedia(in: timelineID).first { throw CompositionError.missingMedia(media) }
    }

    /// What to say ended the export of `timelineID` with `error`: a file
    /// that has gone since it started, by name, rather than how its reads
    /// failed (F75).
    static func cause(of error: any Error, in project: EditingProject, timelineID: UUID) -> any Error {
        project.missingMedia(in: timelineID).first.map(CompositionError.missingMedia) ?? error
    }

    /// Throws when a movie of `timelineID` has frames too large to draw
    /// (`FrameMemory`), which a movie's build would find only after its
    /// clips' copies. Built as the viewer builds, which needs none.
    static func checkFrames(_ project: EditingProject, timelineID: UUID) async throws {
        try FrameMemory.check(await CompositionExporter.buildComposedTimeline(for: project, timelineID: timelineID, forPreview: true))
    }
}
