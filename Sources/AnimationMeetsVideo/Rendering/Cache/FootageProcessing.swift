import CoreMedia
import Foundation

/// A clip of a timeline whose footage is still being copied to ProRes
/// (docs/rendering.md, "Before a copy is ready"): until it is, the viewer
/// draws it from the original, which scrubs slowly and can leave the
/// last frame drawn, another clip's, on screen. The viewer covers it with
/// a notice, and the timeline marks it.
struct ProcessingSpan: Equatable, Sendable {
    var clipID: UUID
    /// Where the clip is on the timeline.
    var range: CMTimeRange
    /// The footage's name, or a nested timeline's.
    var name: String
}

enum FootageProcessing {
    /// The clips of timeline `timelineID` whose picture reads a stretch of
    /// `unmade`, the copies not made yet (`ViewerCopies.unmade`). A nested
    /// timeline's clip is one whole while anything in it is.
    static func spans(in project: EditingProject, timelineID: UUID, unmade: [ViewerCopies.Wanted]) -> [ProcessingSpan] {
        guard !unmade.isEmpty, let timeline = project.timeline(id: timelineID) else { return [] }
        var spans: [ProcessingSpan] = []
        for layer in timeline.layers where layer.kind == .video {
            for clip in layer.clips where clip.streams != .audio {
                var visited: Set<UUID> = [timelineID]
                guard let name = waiting(clip, in: project, unmade: unmade, visited: &visited) else { continue }
                spans.append(ProcessingSpan(clipID: clip.id, range: CMTimeRange(start: clip.startOffset, end: clip.endOffset), name: name))
            }
        }
        return spans.sorted { $0.range.start < $1.range.start }
    }

    /// What `clip` waits for, by name; nil when it waits for nothing.
    private static func waiting(_ clip: TimelineClip, in project: EditingProject, unmade: [ViewerCopies.Wanted], visited: inout Set<UUID>) -> String? {
        switch clip.source {
        case .media(let assetID):
            guard let asset = project.mediaClip(id: assetID) else { return nil }
            // In the file's own time, as the copies are.
            let used = CMTimeRange(
                start: asset.fileTime(forSourceTime: CMTimeMinimum(clip.trimStart, clip.trimEnd)),
                end: asset.fileTime(forSourceTime: CMTimeMaximum(clip.trimStart, clip.trimEnd))
            )
            let reads = unmade.contains { $0.assetID == assetID && $0.range.intersection(used).duration > .zero }
            return reads ? asset.name : nil
        case .timeline(let nestedID):
            guard visited.insert(nestedID).inserted, let nested = project.timeline(id: nestedID) else { return nil }
            for layer in nested.layers where layer.kind == .video {
                for inner in layer.clips where inner.streams != .audio {
                    if waiting(inner, in: project, unmade: unmade, visited: &visited) != nil { return nested.name }
                }
            }
            return nil
        case .adjustment, .graphic:
            return nil
        }
    }

    /// The spans at timeline time `time`.
    static func spans(_ spans: [ProcessingSpan], at time: CMTime) -> [ProcessingSpan] {
        spans.filter { $0.range.start <= time && time < $0.range.end }
    }
}
