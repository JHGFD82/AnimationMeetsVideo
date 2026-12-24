import CoreMedia
import Foundation

/// How the Pattern Designer shows the pattern being made
/// (docs/pattern-designer.md, "The designer").
enum PatternView: String, CaseIterable, Identifiable, Sendable {
    /// Its layers alone, as any timeline's.
    case art
    /// The instance being edited where it is, and those around it dimmed.
    case neighbors
    /// The finished pattern, as a clip of it the size of its frame shows it.
    case pattern

    var id: Self { self }

    var name: String {
        switch self {
        case .art: "Art"
        case .neighbors: "Art with Neighbors"
        case .pattern: "Pattern"
        }
    }

    /// Whether the art is where it is in the pattern's frame, so that
    /// handles on it are too.
    var showsArtInPlace: Bool { self != .pattern }
}

/// What the viewer is asked for while a pattern is being made. The clip and
/// the copy of the pattern it stands in for the timeline with keep their IDs
/// for as long as the designer is open, or each redraw would be an edit.
struct PatternShowing: Equatable {
    var view: PatternView
    var copyID = UUID()
    var placement: Effect
    /// The finished pattern without its ripples: Show Ripple is off.
    var isAtRest = false

    init(_ view: PatternView, in frame: CGSize) {
        self.view = view
        placement = .patternPlacement(in: frame)
    }
}

extension EditingProject {
    /// The project as the viewer shows it for a view of the pattern
    /// `timelineID`, whose timeline then holds one clip of a copy of it:
    /// never saved, rendered or exported, since only the viewer is given it.
    func viewingPattern(_ timelineID: UUID, as showing: PatternShowing) -> EditingProject {
        guard showing.view != .art, let index = timelines.firstIndex(id: timelineID), timelines[index].isPattern, timelines[index].hasClips
        else { return self }
        var copy = timelines[index]
        copy.id = showing.copyID
        copy.pattern?.dimsNeighbors = showing.view == .neighbors
        if showing.isAtRest { copy.pattern?.ripples = [] }
        // The project's music plays in the timeline shown, not in what it
        // places.
        let music = copy.layers.filter { $0.kind == .music }
        copy.layers.removeAll { $0.kind == .music }
        copy.versionStamp = EditStamp()
        var clip = TimelineClip(id: showing.copyID, source: .timeline(showing.copyID), startOffset: .zero, trimStart: .zero, trimEnd: copy.duration)
        clip.effects = [showing.placement]
        var shown = self
        shown.timelines[index].pattern = nil
        shown.timelines[index].layers = music + [TimelineLayer(id: showing.copyID, kind: .video, clips: [clip])]
        shown.timelines[index].versionStamp = EditStamp()
        shown.timelines.append(copy)
        return shown
    }
}
