import Foundation

// Making the masks, keys and mattes of a stack one Combined Mask (see
// docs/mask-designer.md, "From a stack and back"). Each cuts what the ones
// before it left, which is what an Intersect does, so they can join a
// Combined Mask in any order and the picture stays as it was.

/// What came of combining masks.
struct MaskGathering: Equatable, Sendable {
    /// The Combined Mask they are now in.
    var mask: UUID
    /// What was put together, of the stack, the Combined Mask itself with
    /// them where it was one of them.
    var combined: [UUID]
    /// The names of what was between them that they now cut on the other side
    /// of, where that can show.
    var passed: [String] = []
    /// The names of the Combined Masks that couldn't join without cutting
    /// something else than they did.
    var left: [String] = []
    /// The names of the effects that read the picture before one of them,
    /// where that is now another: before them all.
    var readers: [String] = []
    /// The Combined Mask they joined has an Expand, Feather, Keep or Amount
    /// of its own, which now works on them too.
    var sharesSettings = false

    /// Whether the picture is as it was.
    var isExact: Bool { passed.isEmpty && readers.isEmpty && !sharesSettings }
}

extension [Effect] {
    /// The masks, keys, mattes and Combined Masks of the stack, in order.
    var stackMasks: [Effect] { filter { $0.part == nil && $0.missing == nil && $0.kind.cutsPicture } }

    /// Whether what a Combined Mask keeps is all of its first part that the
    /// others leave, as masks one after another would.
    fileprivate func cutsAsStack(_ mask: Effect) -> Bool {
        let parts = maskParts(of: mask.id)
        guard let first = parts.first else { return true }
        // Mixed in, an Add begins from nothing and an Intersect from all.
        let amount = first.control(.amount)
        let isWhole = first.part?.mode.startsEmpty != true || amount.map { !$0.enabled || $0.isNoOp && !$0.isAnimated } ?? true
        return isWhole && parts.dropFirst().allSatisfy { $0.part?.mode.startsEmpty == false }
    }

    /// Whether `mask` cuts the same before `effect` as after it.
    fileprivate func commutes(_ mask: Effect, with effect: Effect) -> Bool {
        guard effect.enabled, effect.missing == nil else { return effect.missing == nil }
        if effect.kind.cutsPicture || effect.kind.isKeyframing { return true }
        if effect.kind == .transform, effect.controls.allSatisfy({ $0.isNoOp && !$0.isAnimated }) { return true }
        // A key goes by the colors that reach it; a shape doesn't.
        let cuts = mask.kind == .combinedMask ? everyMaskPart(of: mask.id) : [mask]
        guard cuts.allSatisfy({ $0.isDrawnMask || $0.kind == .subjectMask || $0.kind == .matte }) else { return false }
        return [.correction, .recolor].contains(effect.kind.category) && !effect.kind.readsBesidePixels
    }
}

extension EditingProject {
    /// Whether `ids` can be made one Combined Mask, or a single key, matte or
    /// mask the first part of one.
    func canCombineIntoMask(_ ids: [UUID], onClip clipID: UUID, in timelineID: UUID) -> Bool {
        var copy = self
        return copy.gatherMasks(ids, onClip: clipID, in: timelineID) != nil
    }

    /// The same as `gatherMasks`, for the mask's ID alone.
    @discardableResult
    mutating func combineIntoMask(_ ids: [UUID], onClip clipID: UUID, in timelineID: UUID) -> UUID? {
        gatherMasks(ids, onClip: clipID, in: timelineID)?.mask
    }

    /// Makes masks, keys and mattes of a clip's stack, wherever they are in
    /// it, parts of one Combined Mask that cuts as they did: `named`, or one
    /// of `ids`, whose parts the rest go after, or a new one. A Combined Mask
    /// among them gives it its parts. It goes where the first or the last of
    /// them was, whichever has fewer effects between change what is seen. A
    /// Chroma Key's Spill Suppression, which a part's alpha can't carry,
    /// becomes a Spill Suppressor after it. Nil when there is nothing to
    /// combine.
    @discardableResult
    mutating func gatherMasks(_ ids: [UUID], into named: UUID? = nil, onClip clipID: UUID, in timelineID: UUID) -> MaskGathering? {
        guard let clip = clipAndLayer(clipID, in: timelineID)?.clip else { return nil }
        // With a clip's drawings and its Keyframing effects, which stay.
        let effects = clip.effects, stack = effects.filter { $0.part == nil }, shown = Set(clip.stackEffects.map(\.id))
        var picked = effects.stackMasks.filter { ids.contains($0.id) || $0.id == named }
        guard Set(ids).isSubset(of: picked.map(\.id)) else { return nil }

        // Of those that must come first, for an Add or Difference in them or
        // settings of their own, there can be one.
        let combined = picked.filter { $0.kind == .combinedMask }
        let mixed = combined.filter { !effects.cutsAsStack($0) }, set = combined.filter { !$0.leavesMaskWhole }
        let base = named.flatMap { id in combined.first { $0.id == id } } ?? set.first ?? mixed.first ?? combined.first
        let first = base.flatMap { base in mixed.contains { $0.id == base.id } ? base : mixed.first { $0.leavesMaskWhole } } ?? base
        let left = combined.filter { mask in
            mask.id != base?.id && (!mask.leavesMaskWhole || mask.id != first?.id && mixed.contains { $0.id == mask.id })
        }
        picked.removeAll { mask in left.contains { $0.id == mask.id } }
        guard picked.contains(where: { $0.id != base?.id }) else { return nil }

        let places = picked.compactMap { stack.index(of: $0.id) }
        guard let top = places.min(), let bottom = places.max() else { return nil }
        /// The effects between that show the difference, with the masks at `place`.
        func passed(at place: Int) -> [Effect] {
            stack[top...bottom].enumerated().compactMap { offset, effect in
                let at = top + offset
                guard shown.contains(effect.id), !picked.contains(where: { $0.id == effect.id }) else { return nil }
                let moved = zip(picked, places).filter { min($0.1, place) < at && at < max($0.1, place) }
                // One that reads the picture before a mask stays after it.
                let isStranded = place > at && effect.against.map { read in moved.contains { $0.0.id == read } } == true
                return isStranded || moved.contains { !effects.commutes($0.0, with: effect) } ? effect : nil
            }
        }
        func cost(_ effects: [Effect]) -> Int { effects.reduce(0) { $0 + ($1.kind == .transform || $1.against != nil ? 10 : 1) } }
        let above = passed(at: top), below = passed(at: bottom)
        let place = cost(above) < cost(below) ? top : bottom, between = place == top ? above : below

        // Before the whole is what was before the first of them, and what else
        // has been put before it.
        let took = Set(picked.map(\.id)), isMoved = place > top && stack[top..<place].contains { $0.enabled && shown.contains($0.id) && !took.contains($0.id) }
        let readers = effects.filter { effect in
            effect.enabled && effect.against.map { $0 != stack[top].id && took.contains($0) || $0 == stack[top].id && isMoved } == true
        }

        guard let maskID = base?.id ?? addEffect(.combinedMask, toClip: clipID, in: timelineID) else { return nil }
        let ordered = (first.map { [$0] } ?? []) + picked.filter { $0.id != first?.id }
        editClip(clipID, in: timelineID) { clip in
            guard var mask = clip.effects.first(id: maskID) else { return }
            mask.enabled = base == nil || picked.contains { $0.enabled }
            var parts: [Effect] = []
            for (index, source) in ordered.enumerated() {
                guard source.kind == .combinedMask else {
                    var part = source
                    part.part = MaskPart(mask: maskID, mode: .intersect)
                    parts.append(part)
                    continue
                }
                let own = effects.maskParts(of: source.id)
                for (at, outer) in own.enumerated() {
                    for var part in [outer] + effects.maskParts(of: source.id, within: outer.id) {
                        part.part?.mask = maskID
                        if index > 0, at == 0, part.id == outer.id, outer.part?.mode.startsEmpty == true { part.part?.mode = .intersect }
                        if !source.enabled, mask.enabled, part.id == outer.id { part.enabled = false }
                        parts.append(part)
                    }
                }
            }
            let kept = Set(parts.map(\.id))
            let others = clip.effects.filter { $0.part != nil && !kept.contains($0.id) }
            let rest = stack.enumerated().flatMap { index, effect in
                (took.contains(effect.id) ? [] : [effect]) + (index == place ? [mask] : [])
            }
            clip.effects = parts + others + rest
            // What read one of them reads the whole.
            for index in clip.effects.indices where clip.effects[index].against.map(took.contains) == true { clip.effects[index].against = maskID }
            clip.effects.settleMaskParts()
        }
        for key in picked where key.kind != .combinedMask { addDespill(for: key, after: maskID, ofClip: clipID, in: timelineID) }
        // A Combined Mask now gone may have had a control driven.
        removeOrphanedKeyframing(onClip: clipID, in: timelineID)
        return MaskGathering(
            mask: maskID, combined: picked.map(\.id), passed: between.map(\.displayName), left: left.map(\.displayName), readers: readers.map(\.displayName),
            sharesSettings: base.map { !$0.leavesMaskWhole } ?? false
        )
    }
}
