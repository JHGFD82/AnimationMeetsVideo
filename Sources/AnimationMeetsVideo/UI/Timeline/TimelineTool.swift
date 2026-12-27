import Foundation

/// What dragging and clicking clips in the timeline does.
enum TimelineTool: String, CaseIterable, Identifiable {
    /// Select, move and trim clips.
    case arrow
    /// Click a clip to split it there.
    case blade
    /// Drag a clip to change which part of its footage it plays; its edges
    /// stay put unless the file runs out.
    case slip
    /// Drag a clip's edge to change how fast it plays rather than how much
    /// of its footage it plays; the other edge stays put
    /// (`EditingProject.resolvedRetime`). Its middle does nothing: a move
    /// pushes the clips after it along, and a retime never may.
    case retime
    /// Drag a clip's edge to repeat the part of its footage it plays, more
    /// or fewer times (`EditingProject.resolvedLoopEdge`). Its middle moves
    /// it, as the arrow does.
    case loop

    /// Whether its drag of a clip's edge moves that edge.
    var dragsEdges: Bool {
        switch self {
        case .arrow, .retime, .loop: true
        case .blade, .slip: false
        }
    }

    /// Whether a press on a transition joining two clips goes through to
    /// the edges under it. With the tools that change what an edge does,
    /// the edges are what is meant, and the transition covers them both.
    var reachesUnderTransitions: Bool { self == .retime || self == .loop }

    var id: Self { self }

    var name: String {
        switch self {
        case .arrow: "Arrow"
        case .blade: "Blade"
        case .slip: "Slip"
        case .retime: "Retime"
        case .loop: "Loop"
        }
    }

    var systemImage: String {
        switch self {
        case .arrow: "cursorarrow"
        case .blade: "scissors"
        case .slip: "film"
        case .retime: "speedometer"
        case .loop: Design.Symbol.loopedClip
        }
    }

    /// Slip is Y, as in Premiere; Retime is R, as Premiere's Rate Stretch.
    /// Loop is O, since L plays forward and C loops playback.
    var shortcutKey: Character {
        switch self {
        case .arrow: "a"
        case .blade: "b"
        case .slip: "y"
        case .retime: "r"
        case .loop: "o"
        }
    }

    var help: String {
        switch self {
        case .arrow: "Arrow (A): select, move and trim clips"
        case .blade: "Blade (B): click a clip to split it"
        case .slip: "Slip (Y): drag a clip to change which part of its footage it plays"
        case .retime: "Retime (R): drag a clip's edge to change its speed; no other clip moves"
        case .loop: "Loop (O): drag a clip's edge to repeat it, or its middle to move it"
        }
    }

    init?(shortcutKey: Character) {
        guard let match = Self.allCases.first(where: { $0.shortcutKey == shortcutKey }) else { return nil }
        self = match
    }
}
