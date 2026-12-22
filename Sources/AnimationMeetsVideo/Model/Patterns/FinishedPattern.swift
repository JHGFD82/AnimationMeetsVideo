import CoreGraphics
import CoreMedia
import Foundation

// A pattern as it is shown by itself, in the browser and along its clips:
// not its art, as in the editor, but the finished pattern
// (docs/pattern-designer.md, "Thumbnails").
extension Timeline {
    /// The bounds a pattern is shown in by itself: its frame, or its cell
    /// at its start where that is larger. A plain timeline's frame.
    var shownSize: CGSize {
        guard let pattern else { return frameSize }
        let corners = pattern.resolved(at: .zero).geometry.corners
        func reach(_ side: KeyPath<CGPoint, CGFloat>) -> CGFloat {
            let sides = corners.map { $0[keyPath: side] }
            return ((sides.max() ?? 0) - (sides.min() ?? 0)).rounded(.up)
        }
        return CGSize(
            width: min(16_384, max(frameSize.width, reach(\.x))), height: min(16_384, max(frameSize.height, reach(\.y)))
        )
    }

    /// The symbol of a timeline: a pattern has one of its own.
    var systemImage: String { isPattern ? "square.grid.3x3" : "rectangle.stack" }
}

extension EditingProject {
    /// The project to draw `timelineID` from by itself, and the timeline of
    /// it that is drawn: for a pattern, one added that places the pattern,
    /// at its own size, for as long as it lasts.
    func showing(_ timelineID: UUID) -> (project: EditingProject, timelineID: UUID) {
        guard let pattern = timeline(id: timelineID), pattern.isPattern, pattern.duration > .zero else { return (self, timelineID) }
        var shown = Timeline(
            name: pattern.name, layers: [], frameSize: pattern.shownSize, frameRate: pattern.frameRate, colorSpace: pattern.colorSpace
        )
        var clip = TimelineClip(source: .timeline(timelineID), startOffset: .zero, trimStart: .zero, trimEnd: pattern.duration)
        clip.effects = [.patternPlacement(in: shown.frameSize)]
        shown.layers = [TimelineLayer(kind: .video, clips: [clip])]
        var project = self
        project.timelines.append(shown)
        project.setActualSize(ofPatternClips: [clip.id], in: shown.id) { _ in .zero }
        return (project, shown.id)
    }
}
