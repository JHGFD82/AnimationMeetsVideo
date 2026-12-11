import CoreMedia
import Foundation

// Working on the effects of several clips at once (see docs/effects.md,
// "Several clips at once"). The effects panel shows one of the clips
// picked together, the one clicked last, and what is done to its effects
// is done to the matching effect of each of the others: the effect of the
// same kind, in the same stack, with as many of that kind above it. A
// control matches the same way within its effect, by kind and by how many
// of that kind come before it.

extension TimelineClip {
    /// This clip's effect matching `effectID` of `source` (see above); nil
    /// when `source` has no such effect or this clip has no match for it.
    func effect(matching effectID: UUID, of source: TimelineClip) -> Effect? {
        guard let stack = source.stack(holding: effectID),
              let index = source[keyPath: stack].index(of: effectID)
        else { return nil }
        let kind = source[keyPath: stack][index].kind
        let place = source[keyPath: stack][..<index].filter { $0.kind == kind }.count
        let same = self[keyPath: stack].filter { $0.kind == kind }
        return same.indices.contains(place) ? same[place] : nil
    }
}

extension Effect {
    /// The place among this effect's controls of the one matching the
    /// control at `index` of `other` (see above).
    fileprivate func controlIndex(matching index: Int, of other: Effect) -> Int? {
        let kind = other.controls[index].kind
        let place = other.controls[..<index].filter { $0.kind == kind }.count
        let same = controls.indices.filter { controls[$0].kind == kind }
        return same.indices.contains(place) ? same[place] : nil
    }

    /// This effect with what changed from `before` to `after` (another
    /// clip's matching effect, edited) brought over: each control that
    /// changed takes its value and keyframes, `shift` later, as a pasted
    /// one does; a control added is added, and one taken away taken away;
    /// and whether it is on, its text, expression and what it listens to,
    /// where those changed. What didn't change stays this effect's own, so
    /// clips that differed keep their differences in the rest. Controls in
    /// `driven` (a Keyframing effect makes their keyframes) are left.
    func applying(changeFrom before: Effect, to after: Effect, shift: CMTime, leaving driven: Set<UUID> = []) -> Effect {
        guard kind == after.kind else { return self }
        var result = self
        if before.enabled != after.enabled { result.enabled = after.enabled }
        if before.movesAnchor != after.movesAnchor { result.movesAnchor = after.movesAnchor }
        if before.text != after.text { result.text = after.text }
        if before.expression != after.expression { result.expression = after.expression }
        if before.listensTo != after.listensTo { result.listensTo = after.listensTo }

        // Taken away first, matched as they stood before, so the places
        // of what is left match those after.
        let removed = before.controls.indices.filter { after.controls.first(id: before.controls[$0].id) == nil }
        let gone = Set(removed.compactMap { result.controlIndex(matching: $0, of: before) }.map { result.controls[$0].id })
        result.controls.removeAll { gone.contains($0.id) }

        for (index, control) in after.controls.enumerated() {
            var brought = control
            brought.number = control.number.shifted(by: shift)
            if let old = before.controls.first(id: control.id) {
                guard old != control, let target = result.controlIndex(matching: index, of: after),
                      !driven.contains(result.controls[target].id)
                else { continue }
                brought.id = result.controls[target].id
                result.controls[target] = brought
            } else if result.controls.filter({ $0.kind == control.kind }).count
                        < after.controls.filter({ $0.kind == control.kind }).count {
                brought.id = UUID()
                result.controls.append(brought)
            }
        }
        return result
    }
}

extension EditingProject {
    /// Brings what changed in `effectID` of `clipID`, from `before` to how
    /// it is now, over to the matching effect of each of `others` (see
    /// `Effect.applying(changeFrom:to:shift:leaving:)`). Keyframes keep
    /// their distance from the start of each clip's footage, as a paste
    /// keeps them. Clips with no match are left as they are.
    mutating func bringEffectChange(
        _ effectID: UUID, ofClip clipID: UUID, from before: Effect, toClips others: Set<UUID>, in timelineID: UUID
    ) {
        guard let source = clipAndLayer(clipID, in: timelineID)?.clip,
              let after = source.effect(id: effectID), after != before, !after.kind.isKeyframing
        else { return }
        for id in others where id != clipID {
            guard let clip = clipAndLayer(id, in: timelineID)?.clip,
                  let match = clip.effect(matching: effectID, of: source)
            else { continue }
            let driven = Set(match.controls.map(\.id).filter { controlID in
                keyframingEffect(driving: .control(effectID: match.id, controlID: controlID), in: clip) != nil
            })
            let changed = match.applying(
                changeFrom: before, to: after, shift: CMTimeSubtract(clip.trimStart, source.trimStart), leaving: driven
            )
            if changed != match { editEffect(match.id, ofClip: id, in: timelineID) { $0 = changed } }
        }
    }

    /// Brings the clip's own settings the effects panel shows that changed
    /// from `before` to how `clipID` is now over to each of `others`: its
    /// anchor point, volume and pan, keyframes kept the same distance from
    /// the start of its footage, and its shutter.
    mutating func bringClipChange(ofClip clipID: UUID, from before: TimelineClip, toClips others: Set<UUID>, in timelineID: UUID) {
        guard let after = clipAndLayer(clipID, in: timelineID)?.clip, after != before else { return }
        for id in others where id != clipID {
            guard let clip = clipAndLayer(id, in: timelineID)?.clip else { continue }
            let shift = CMTimeSubtract(clip.trimStart, after.trimStart)
            let hasPicture = hasEffectStack(clip), hasSound = playsAudio(clip)
            editClip(id, in: timelineID) { clip in
                if before.anchorPoint != after.anchorPoint, hasPicture { clip.anchorPoint = after.anchorPoint.shifted(by: shift) }
                if before.shutter != after.shutter, hasPicture { clip.shutter = after.shutter }
                if before.volume != after.volume, hasSound { clip.volume = after.volume.shifted(by: shift) }
                if before.pan != after.pan, hasSound { clip.pan = after.pan.shifted(by: shift) }
            }
        }
    }

    /// Adds an effect of `kind` to each of the clips that can take it, as
    /// `addEffect(_:toClip:in:at:)` does. Returns the new effects by clip.
    @discardableResult
    mutating func addEffect(_ kind: EffectKind, toClips ids: Set<UUID>, in timelineID: UUID) -> [UUID: UUID] {
        var added: [UUID: UUID] = [:]
        for id in ids {
            if let effectID = addEffect(kind, toClip: id, in: timelineID) { added[id] = effectID }
        }
        return added
    }

    /// Removes the effects with these IDs from `clipID`, and the matching
    /// effect of each of `others`.
    mutating func removeEffects(_ effectIDs: [UUID], fromClip clipID: UUID, andMatchesOn others: Set<UUID>, in timelineID: UUID) {
        guard let source = clipAndLayer(clipID, in: timelineID)?.clip else { return }
        for id in others where id != clipID {
            guard let clip = clipAndLayer(id, in: timelineID)?.clip else { continue }
            for match in effectIDs.compactMap({ clip.effect(matching: $0, of: source) }) {
                removeEffect(match.id, fromClip: id, in: timelineID)
            }
        }
        for effectID in effectIDs { removeEffect(effectID, fromClip: clipID, in: timelineID) }
    }
}
