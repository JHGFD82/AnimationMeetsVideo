import Foundation

extension EditingProject {
    /// The names of the media a timeline, and the timelines nested in it,
    /// plays whose files aren't there, in the order first met: what its
    /// export would stop at (`CompositionError.missingMedia`). Clips that
    /// are off are skipped, as they draw nothing.
    func missingMedia(in timelineID: UUID) -> [String] {
        var missing: [String] = []
        var seen = Set<UUID>()
        var visited = Set<UUID>()
        func visit(_ id: UUID) {
            guard visited.insert(id).inserted, let timeline = timeline(id: id) else { return }
            for layer in timeline.layers {
                for clip in layer.clips where layer.plays(clip) {
                    switch clip.source {
                    case .timeline(let nested):
                        visit(nested)
                    case .media(let mediaID):
                        guard seen.insert(mediaID).inserted, let media = mediaClip(id: mediaID), let url = media.url,
                              !FileManager.default.fileExists(atPath: url.path) else { continue }
                        missing.append(media.name)
                    default:
                        continue
                    }
                }
            }
        }
        visit(timelineID)
        return missing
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

    /// Throws when a movie of `timelineID` has frames too large to draw
    /// (`FrameMemory`), which a movie's build would find only after its
    /// clips' copies. Built as the viewer builds, which needs none.
    static func checkFrames(_ project: EditingProject, timelineID: UUID) async throws {
        try FrameMemory.check(await CompositionExporter.buildComposedTimeline(for: project, timelineID: timelineID, forPreview: true))
    }
}
