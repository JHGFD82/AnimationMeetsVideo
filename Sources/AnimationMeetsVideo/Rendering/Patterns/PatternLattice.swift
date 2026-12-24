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
    /// The clips whose paths the clip's Joins go by, itself among them where
    /// one of those goes by its own.
    var paths: [ClipStack] = []
    /// The cell in the frame being drawn, where it follows the art.
    var followed: PatternCell?

    /// Nil for a plain timeline.
    init?(_ timeline: Timeline, paths: [ClipStack] = []) {
        guard let pattern = timeline.pattern else { return nil }
        patternID = timeline.id
        layout = pattern.layout
        cell = pattern.cell
        cutLayers = timeline.cutLayers
        self.paths = paths
    }

    var followsArt: Bool { cell.choice(.cellFollowsArt) == OnOff.on }

    /// The pattern at `time`, in its own time.
    func pattern(at time: CMTime) -> ResolvedPattern {
        var pattern = ResolvedPattern(layout: layout, cell: cell, at: time)
        if pattern.followsArt, let followed { pattern.cell = followed }
        return pattern
    }

    /// Itself with the paths' clips as they are in `clips`; nil when
    /// `effects`, the clip's new ones, go by a path of a clip it hasn't.
    func withValues(from clips: [UUID: TimelineClip], for effects: [Effect]) -> PatternLattice? {
        var copy = self
        if let cell = clips[patternID]?.effects.first { copy.cell = cell }
        for index in paths.indices {
            guard let id = paths[index].clipID, let clip = clips[id] else { continue }
            copy.paths[index].effects = clip.effects
            copy.paths[index].anchorPoint = clip.anchorPoint
        }
        let missing = ([effects] + copy.paths.map(\.effects)).reduce(into: Set<UUID>()) { $0.formUnion($1.joinedPathIDs) }
            .subtracting(copy.paths.flatMap(\.effects).map(\.id))
        // One that is nowhere holds nothing.
        guard missing.isEmpty || !clips.values.contains(where: { clip in clip.effects.contains { missing.contains($0.id) } }) else { return nil }
        return copy
    }

    func plane(at time: CMTime, frameCenter: CGPoint) -> PatternPlane {
        PatternPlane(pattern(at: time), frame: CGSize(width: frameCenter.x * 2, height: frameCenter.y * 2)).with(paths, at: time)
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
