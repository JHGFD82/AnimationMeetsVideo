import Foundation

/// What dragging and clicking clips in the timeline does.
enum TimelineTool: String, CaseIterable, Identifiable {
    /// Select, move and trim clips.
    case arrow
    /// Click a clip to split it there.
    case blade
    /// Drag a clip's middle to slip the footage it plays, or with Option to
    /// slide the clip between its neighbours; drag its edge to ripple it,
    /// or the cut it shares with another clip to roll that (`TrimEdit`).
    /// Where the press is, and whether Option is held, says which.
    case trim
    /// Drag a clip's edge to change how fast it plays rather than how much
    /// of its footage it plays; the other edge stays put
    /// (`EditingProject.resolvedRetime`). Its middle moves it, as the arrow
    /// does.
    case retime
    /// Drag a clip's edge to repeat the part of its footage it plays, more
    /// or fewer times (`EditingProject.resolvedLoopEdge`). Its middle moves
    /// it, as the arrow does.
    case loop

    /// Whether its drag of a clip's edge moves that edge by the clip's trim
    /// handles. The Trim tool has parts of its own there (`TrimPart`).
    var dragsEdges: Bool {
        switch self {
        case .arrow, .retime, .loop: true
        case .blade, .trim: false
        }
    }

    /// Whether a press on a transition joining two clips goes through to
    /// the edges under it. With the tools that change what an edge does,
    /// the edges are what is meant, and the transition covers them both.
    var reachesUnderTransitions: Bool { self == .trim || self == .retime || self == .loop }

    var id: Self { self }

    var name: String {
        switch self {
        case .arrow: "Arrow"
        case .blade: "Blade"
        case .trim: "Trim"
        case .retime: "Retime"
        case .loop: "Loop"
        }
    }

    var systemImage: String {
        switch self {
        case .arrow: "cursorarrow"
        case .blade: "scissors"
        case .trim: "arrow.left.and.line.vertical.and.arrow.right"
        case .retime: "speedometer"
        case .loop: Design.Symbol.loopedClip
        }
    }

    /// Trim is T, as in Final Cut Pro; Retime is R, as Premiere's Rate Stretch.
    /// Loop is O, since L plays forward and C loops playback.
    var shortcutKey: Character {
        switch self {
        case .arrow: "a"
        case .blade: "b"
        case .trim: "t"
        case .retime: "r"
        case .loop: "o"
        }
    }

    var help: String {
        switch self {
        case .arrow: "Arrow (A): select, move and trim clips"
        case .blade: "Blade (B): click a clip to split it"
        case .trim: "Trim (T): drag a clip to slip it, with Option to slide it, its edge to ripple it, or a cut to roll it"
        case .retime: "Retime (R): drag a clip's edge to change its speed, or its middle to move it"
        case .loop: "Loop (O): drag a clip's edge to repeat it, or its middle to move it"
        }
    }

    /// Y picks Trim too: it was the Slip tool's, as in Premiere, and Trim
    /// still slips where that did.
    init?(shortcutKey: Character) {
        let shortcutKey = shortcutKey == "y" ? "t" : shortcutKey
        guard let match = Self.allCases.first(where: { $0.shortcutKey == shortcutKey }) else { return nil }
        self = match
    }
}
