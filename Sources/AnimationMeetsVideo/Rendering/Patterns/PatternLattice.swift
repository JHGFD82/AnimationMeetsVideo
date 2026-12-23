import CoreGraphics
import CoreMedia
import Foundation

/// The layout of the pattern a clip is in, as its drawing needs it to put
/// the clip's joined points where their Joins say
/// (docs/pattern-designer.md, "Joins").
struct PatternLattice: Sendable {
    /// The pattern's timeline, whose cell a held drag may change
    /// (`DrawClip.withValues`).
    var patternID: UUID
    var layout: PatternLayout
    var cell: Effect
    var cutLayers: Set<UUID>
    /// The cell in the frame being drawn, where it follows the art.
    var followed: PatternCell?

    /// Nil for a plain timeline.
    init?(_ timeline: Timeline) {
        guard let pattern = timeline.pattern else { return nil }
        patternID = timeline.id
        layout = pattern.layout
        cell = pattern.cell
        cutLayers = timeline.cutLayers
    }

    var followsArt: Bool { cell.choice(.cellFollowsArt) == OnOff.on }

    /// The pattern at `time`, in its own time.
    func pattern(at time: CMTime) -> ResolvedPattern {
        var pattern = ResolvedPattern(layout: layout, cell: cell, at: time)
        if pattern.followsArt, let followed { pattern.cell = followed }
        return pattern
    }

    func plane(at time: CMTime, frameCenter: CGPoint) -> PatternPlane {
        PatternPlane(pattern(at: time), frame: CGSize(width: frameCenter.x * 2, height: frameCenter.y * 2))
    }
}

extension DrawClip {
    /// Itself and the clips of its own timeline in it: a masked layer's and
    /// its mask's, and those an adjustment reaches.
    var ownClips: [DrawClip] {
        switch content {
        case .media, .graphic, .group: [self]
        case .adjustment(let adjustment): [self] + adjustment.reached.flatMap(\.ownClips)
        case .masked(let masked): (masked.clips + masked.mask + masked.under).flatMap(\.ownClips)
        }
    }

    /// Whether a Join holds a point of its art.
    var hasJoins: Bool { ownClips.contains { $0.stack.hasJoins } }

    /// The same with its Joins held to the lines of a layout with `cell`.
    func joined(to cell: PatternCell) -> DrawClip {
        var copy = self
        copy.stack.lattice?.followed = cell
        switch content {
        case .media, .graphic, .group:
            break
        case .adjustment(var adjustment):
            adjustment.reached = adjustment.reached.map { $0.joined(to: cell) }
            copy.content = .adjustment(adjustment)
        case .masked(var masked):
            masked.clips = masked.clips.map { $0.joined(to: cell) }
            masked.mask = masked.mask.map { $0.joined(to: cell) }
            masked.under = masked.under.map { $0.joined(to: cell) }
            copy.content = .masked(masked)
        }
        return copy
    }
}
