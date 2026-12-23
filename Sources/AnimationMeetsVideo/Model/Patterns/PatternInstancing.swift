import Foundation

// Where in its stack a pattern's layer is instanced
// (docs/pattern-designer.md, "Effects inside a pattern"): the compositor
// and the effects panel both go by this.

extension EffectKind {
    /// Whether it draws from its clip at other moments, which it can only
    /// for each instance's own art. A moment no time ago is only the
    /// picture as it reached the effect.
    var readsOtherMoments: Bool {
        definition.package?.pictures.contains { $0.source == .motion || ($0.source == .moment && $0.delay?.text != "0") } ?? false
    }

    /// Whether, in a pattern, it is drawn on the instances together: it
    /// reads around its pixel.
    var worksOnInstances: Bool { readsBesidePixels && !readsOtherMoments }

    /// Whether it has one direction over the instances together, which
    /// those turned or flipped don't have. One with a place in the frame is
    /// drawn for each instance as its own.
    var hasDirectionOverInstances: Bool {
        worksOnInstances && definition.package?.isPlacedInFrame != true && definition.controlKinds.contains { $0.unit == "°" }
    }
}

extension TimelineClip {
    /// The effect its layer is instanced just before, in a pattern: the
    /// first that reads around its pixel, or what is below; nil when it is
    /// instanced after them all. An adjustment has no art of its own, so
    /// all its effects work on the instances.
    var instancingEffect: UUID? {
        if source == .adjustment { return stackEffects.first?.id }
        let first = effects.lastIndex { !$0.isNoOp && $0.part == nil && $0.kind.readsOtherMoments }.map { $0 + 1 } ?? 0
        return effects[first...].first { effect in
            guard !effect.isNoOp, effect.part == nil else { return false }
            return effect.kind == .blending ? effect.against == nil : effect.kind.worksOnInstances
        }?.id
    }

    /// Whether `effectID` works on the instances together in a pattern.
    func worksOnInstances(_ effectID: UUID) -> Bool {
        guard let line = instancingEffect, let from = effects.index(of: line), let index = effects.index(of: effectID) else { return false }
        return index >= from
    }
}

extension EditingProject {
    /// What a pattern changes about an effect of one of its clips.
    func patternNote(for effect: Effect, in clip: TimelineClip, of timeline: Timeline) -> EffectNote? {
        guard let pattern = timeline.pattern, clip.worksOnInstances(effect.id), !effect.isNoOp else { return nil }
        if effect.kind == .transform {
            guard effect.controls.contains(where: { $0.kind != .opacity && !$0.isNoOp }) else { return nil }
            return EffectNote(
                text: "The layer is already repeated here, so only Opacity works. Drag it above the line to move the art.", dims: false
            )
        }
        if effect.kind.hasDirectionOverInstances, pattern.layout.turnsOrFlips {
            return EffectNote(
                text: "It has one direction over the whole pattern, so turned and flipped instances no longer match.", dims: false
            )
        }
        return nil
    }
}

extension PatternLayout {
    /// Whether any of its instances is turned or flipped.
    var turnsOrFlips: Bool { self != .grid && self != .hexagon }
}
