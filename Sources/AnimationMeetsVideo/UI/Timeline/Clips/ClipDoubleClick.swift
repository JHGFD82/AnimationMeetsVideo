import CoreGraphics
import SwiftUI

/// What a double-click on a clip opens: the designer of what it is, or of
/// the transition under the pointer.
enum ClipDoubleClick: Equatable {
    /// A nested timeline, or a pattern in its designer.
    case nested
    /// A song's Beat Match.
    case beatMatch
    case motion
    case transition(TransitionEdge)
    case effect(EffectDesignerKind)

    /// With `tool` on `clip`, over its transition at `edge` if any. Nil
    /// opens nothing: the tools whose clicks do something else, a clip
    /// with nothing to open, and a pattern's timeline, where the designers
    /// open from the menus alone.
    static func opening(
        _ clip: TimelineClip, with tool: TimelineTool, over edge: TransitionEdge? = nil, isLocked: Bool = false, inPattern: Bool = false,
        offered: ClipBlockHandlers.Offered, designers: [EffectDesignerKind]
    ) -> ClipDoubleClick? {
        guard watches(tool), !inPattern else { return nil }
        if offered.beatMatch { return .beatMatch }
        if tool == .retime { return offered.motionDesign && !isLocked ? .motion : nil }
        if let edge {
            // A sound's crossfade has no designer.
            guard !isLocked, clip.transition(at: edge)?.kind.isAudio == false else { return nil }
            return .transition(edge)
        }
        if offered.openNested { return .nested }
        // Open in the Motion Designer, which nothing else may open.
        guard !isLocked else { return nil }
        let kind = EffectDesignerKind.main(for: clip)
        return designers.contains(kind) ? .effect(kind) : nil
    }

    static func watches(_ tool: TimelineTool) -> Bool { tool == .arrow || tool == .retime }
}

extension EffectDesignerKind {
    /// The one a clip is worked on in first, of those `offered`: footage's
    /// colors, whatever is drawn over it, and for a clip that is only
    /// drawn, what it draws.
    static func main(for clip: TimelineClip) -> EffectDesignerKind {
        clip.source == .graphic ? main(ofDrawing: clip.effects) : .color
    }

    /// A waveform may follow a shape, and the Shape Designer has text beside
    /// its shapes, so each comes before what it may hold.
    static func main(ofDrawing effects: [Effect]) -> EffectDesignerKind {
        let drawn = Set(effects.compactMap { designing($0.kind) })
        return [.waveform, .shape, .text].first(where: drawn.contains) ?? .color
    }
}
