import CoreMedia
import Foundation

// What a Keyframing effect starts from: the control as it was before the
// effect first wrote to it (see docs/keyframing-effects.md, "Base and
// Result"). It is edited in the Keyframe Designer, with Base chosen, and by
// dragging in the viewer; the effect makes its keyframes again from it.

extension Effect {
    /// Whether the control's own keyframes can be seen in what this
    /// Keyframing effect makes of them: not where it replaces every
    /// component (of `width`) for the whole clip.
    func showsBase(width: Int) -> Bool {
        guard let setup = keyframing else { return false }
        if kind.reshapesTarget || kind == .expression || setup.combine != .replace || setup.range != nil { return true }
        return setup.component != nil && width > 1
    }

    /// Whether a drag in the viewer can move what this Keyframing effect
    /// starts from, so that the result goes where it is dragged: where it
    /// adds to the control or scales it. One that reshapes the control's
    /// keyframes or runs code makes something else of them.
    var carriesDrags: Bool {
        guard let setup = keyframing, enabled else { return false }
        return !kind.reshapesTarget && kind != .expression && setup.combine != .replace
    }
}

extension TimelineClip {
    /// The Keyframing effect that keeps `target` from being dragged in the
    /// viewer, if one does.
    func driverRefusingDrags(of target: KeyframingTarget) -> Effect? {
        effects.first { effect in
            guard effect.keyframing?.target == target else { return false }
            return !effect.carriesDrags || hasKeyframingEdits(effect)
        }
    }

    /// Whether the keyframes `effect` wrote have been changed by hand since
    /// (in a project from an earlier version), which making them again
    /// would undo.
    func hasKeyframingEdits(_ effect: Effect) -> Bool {
        guard let setup = effect.keyframing, let written = setup.writtenPrint, let number = setup.target.flatMap({ number(of: $0) })
        else { return false }
        return EditingProject.fingerprint(of: number) != written
    }

    /// The bases that put each driven control where a drag from this clip
    /// to `edited` took it at source time `time`, by Keyframing effect.
    func draggedBases(to edited: TimelineClip, at time: CMTime) -> [UUID: AnimatedValue<ComponentValue>] {
        guard hasKeyframingEffect else { return [:] }
        var bases: [UUID: AnimatedValue<ComponentValue>] = [:]
        for effect in effects where effect.carriesDrags {
            guard let setup = effect.keyframing, let target = setup.target,
                  let from = number(of: target), let to = edited.number(of: target), from != to
            else { continue }
            var base = setup.base ?? EditingProject.removingKeyframes(of: effect.id, from: from)
            let old = from.value(at: time).values, new = to.value(at: time).values
            var values = base.value(at: time).values
            guard old.count == new.count, old.count == values.count else { continue }
            let clamp = clamp(for: target)
            for c in values.indices where new[c] != old[c] {
                var moved = new[c] - old[c]
                // What it is scaled by here; at nothing, no base would show.
                if setup.combine == .multiply, values[c] != 0, abs(old[c] / values[c]) > 1e-3 { moved /= old[c] / values[c] }
                values[c] = clamp(values[c] + moved, c)
            }
            base.set(ComponentValue(values: values), at: time)
            bases[effect.id] = base
        }
        return bases
    }
}

extension EditingProject {
    /// The clip, control and Keyframing effect of a key for a base
    /// (`ParameterKey.isBase`), when a method drives the control.
    private func keyframingDriver(of key: ParameterKey) -> (clip: TimelineClip, target: KeyframingTarget, effect: Effect)? {
        let clipID: UUID, target: KeyframingTarget
        switch key.parameter {
        case .clipVolume(let id): (clipID, target) = (id, .volume)
        case .control(_, let id, let effectID, let controlID): (clipID, target) = (id, .control(effectID: effectID, controlID: controlID))
        default: return nil
        }
        guard let clip = clipAndLayer(clipID, in: key.timelineID)?.clip, let effect = keyframingEffect(driving: target, in: clip) else { return nil }
        return (clip, target, effect)
    }

    /// What the method driving a control starts from; nil when none does.
    func keyframingBase(of key: ParameterKey) -> AnimatedValue<ComponentValue>? {
        guard let found = keyframingDriver(of: key), let number = found.clip.number(of: found.target) else { return nil }
        return found.effect.keyframing?.base ?? Self.removingKeyframes(of: found.effect.id, from: number)
    }

    /// Changes what the method driving a control starts from, and has it
    /// make its keyframes again.
    mutating func editKeyframingBase(of key: ParameterKey, _ change: (inout AnimatedValue<ComponentValue>) -> Void) {
        guard let found = keyframingDriver(of: key), var base = keyframingBase(of: key) else { return }
        let before = base
        change(&base)
        guard base != before else { return }
        setKeyframingBase(base, ofEffect: found.effect.id, onClip: found.clip.id, in: key.timelineID)
    }

    /// Sets what a Keyframing effect starts from, and has it make its
    /// keyframes again; not over ones changed by hand, which the designer
    /// asks about first.
    mutating func setKeyframingBase(_ base: AnimatedValue<ComponentValue>, ofEffect effectID: UUID, onClip clipID: UUID, in timelineID: UUID) {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip, let effect = clip.effect(id: effectID) else { return }
        editClip(clipID, in: timelineID) { clip in
            if let index = clip.effects.index(of: effectID) { clip.effects[index].keyframing?.base = base }
        }
        if !clip.hasKeyframingEdits(effect) { regenerateKeyframes(ofEffect: effectID, onClip: clipID, in: timelineID) }
    }
}
