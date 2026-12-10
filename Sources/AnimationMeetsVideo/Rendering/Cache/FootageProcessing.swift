import CoreMedia
import Foundation

/// A clip of a timeline the viewer doesn't draw from its footage's ProRes
/// copy yet (docs/rendering.md, "Before a copy is ready"): until the copy
/// is made and the viewer built again with it, it is drawn from the
/// original, which scrubs slowly and can leave the last frame drawn,
/// another clip's, on screen. The viewer covers it with a notice over its
/// first frame, blurred and darkened, and the timeline marks it.
struct ProcessingSpan: Equatable, Sendable {
    /// Where a clip's first frame is in its file, for the notice's
    /// backdrop (`ProcessingPosters`).
    struct Poster: Hashable, Sendable {
        var url: URL
        var time: CMTime
    }

    var clipID: UUID
    /// Where the clip is on the timeline.
    var range: CMTimeRange
    /// The footage's name, or a nested timeline's.
    var name: String
    /// The first frame of the clip; of a nested timeline's, the first
    /// waiting clip's in it.
    var poster: Poster?
    /// Its copies are all made; the viewer is still to be built with them.
    var isCopied = false
}

enum FootageProcessing {
    /// The clips of timeline `timelineID` whose picture reads a stretch of
    /// `unmade`, the copies not made yet (`ViewerCopies.unmade`), or of
    /// `unshown`, those made that the viewer's item doesn't read yet
    /// (`ViewerCopies.unshown`). A nested timeline's clip is one whole
    /// while anything in it is.
    static func spans(
        in project: EditingProject, timelineID: UUID, unmade: [ViewerCopies.Wanted], unshown: [ViewerCopies.Wanted] = []
    ) -> [ProcessingSpan] {
        guard !unmade.isEmpty || !unshown.isEmpty, let timeline = project.timeline(id: timelineID) else { return [] }
        let waits = Waits(unmade: unmade, unshown: unshown)
        var spans: [ProcessingSpan] = []
        for layer in timeline.layers where layer.kind == .video {
            for clip in layer.clips where clip.streams != .audio {
                var visited: Set<UUID> = [timelineID]
                guard let wait = waiting(clip, in: project, for: waits, visited: &visited) else { continue }
                spans.append(ProcessingSpan(
                    clipID: clip.id, range: CMTimeRange(start: clip.startOffset, end: clip.endOffset), name: wait.name,
                    poster: wait.poster, isCopied: wait.isCopied
                ))
            }
        }
        return spans.sorted { $0.range.start < $1.range.start }
    }

    private struct Waits {
        var unmade: [ViewerCopies.Wanted]
        var unshown: [ViewerCopies.Wanted]
    }

    private struct Wait {
        var name: String
        var poster: ProcessingSpan.Poster?
        var isCopied: Bool
    }

    /// What `clip` waits for, by name, its first frame, and whether its
    /// copies are made; nil when it waits for nothing.
    private static func waiting(
        _ clip: TimelineClip, in project: EditingProject, for waits: Waits, visited: inout Set<UUID>
    ) -> Wait? {
        switch clip.source {
        case .media(let assetID):
            guard let asset = project.mediaClip(id: assetID) else { return nil }
            // In the file's own time, as the copies are.
            let used = CMTimeRange(
                start: asset.fileTime(forSourceTime: CMTimeMinimum(clip.trimStart, clip.trimEnd)),
                end: asset.fileTime(forSourceTime: CMTimeMaximum(clip.trimStart, clip.trimEnd))
            )
            func reads(_ stretches: [ViewerCopies.Wanted]) -> Bool {
                stretches.contains { $0.assetID == assetID && $0.range.intersection(used).duration > .zero }
            }
            let isUnmade = reads(waits.unmade)
            guard isUnmade || reads(waits.unshown) else { return nil }
            // Backwards, the clip starts on its trim's last frame.
            let first = clip.isReversed ? CMTimeMaximum(used.start, CMTimeSubtract(used.end, CMTime(value: 1, timescale: 600))) : used.start
            return Wait(name: asset.name, poster: asset.url.map { ProcessingSpan.Poster(url: $0, time: first) }, isCopied: !isUnmade)
        case .timeline(let nestedID):
            guard visited.insert(nestedID).inserted, let nested = project.timeline(id: nestedID) else { return nil }
            // Its first waiting clip's frame; copied once all of them are.
            var found: Wait?
            for layer in nested.layers where layer.kind == .video {
                for inner in layer.clips.sorted(by: { $0.startOffset < $1.startOffset }) where inner.streams != .audio {
                    guard let wait = waiting(inner, in: project, for: waits, visited: &visited) else { continue }
                    if found == nil { found = Wait(name: nested.name, poster: wait.poster, isCopied: true) }
                    if !wait.isCopied { found?.isCopied = false }
                }
            }
            return found
        case .adjustment, .graphic:
            return nil
        }
    }

    /// The spans at timeline time `time`.
    static func spans(_ spans: [ProcessingSpan], at time: CMTime) -> [ProcessingSpan] {
        spans.filter { $0.range.start <= time && time < $0.range.end }
    }
}
