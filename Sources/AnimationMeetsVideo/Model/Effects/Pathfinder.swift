import CoreGraphics
import CoreMedia
import Foundation

/// The Shape Designer's pathfinder, on shapes picked together in one stack
/// (see docs/shape-designer.md, "Combining"). Combining keeps every shape,
/// joined as each frame is drawn; merging and dividing make paths of what
/// is drawn at one moment.
extension [Effect] {
    /// Why the shapes `ids` can't be joined, in words for a button's help;
    /// nil when they can.
    func whyNotCombined(_ ids: Set<UUID>) -> String? {
        let picked = pickedShapes(ids)
        guard picked.count >= 2 else { return "Pick two or more shapes first: Command-click adds one" }
        if picked.contains(where: { !self[$0].isCombinableShape }) { return "Close the open path first: it has no inside to combine" }
        let groups = shapeGroups
        guard let base = groups.first(where: { $0.contains(picked[0]) }), let end = base.last else { return nil }
        for index in picked where !base.contains(index) {
            guard let group = groups.first(where: { $0.contains(index) }), Set(group).isSubset(of: picked) else {
                return "Merge the combined shape in front first, or pick all of its shapes"
            }
            if let between = self[end..<index].dropFirst().first(where: { $0.enabled && !$0.kind.drawsShape && !$0.kind.isKeyframing && !$0.kind.animatesText }) {
                return "\u{201C}\(between.displayName)\u{201D} is between the shapes. Move it below them first"
            }
        }
        return nil
    }

    /// Joins the shapes `ids` to the one drawn first of them. Those joined
    /// go right below it in the stack, in the order they were in.
    mutating func combineShapes(_ ids: Set<UUID>, by combining: ShapeCombining) {
        guard combining != .separate, whyNotCombined(ids) == nil else { return }
        let picked = pickedShapes(ids)
        guard let base = shapeGroups.first(where: { $0.contains(picked[0]) }), let end = base.last else { return }
        var moved: [Effect] = []
        for index in picked.dropFirst() {
            self[index].combining = combining
            if !base.contains(index) { moved += self[shapeBlock(at: index)] }
        }
        let after = self[shapeBlock(at: end).upperBound].id
        removeAll { effect in moved.contains { $0.id == effect.id } }
        guard let at = index(of: after) else { return }
        insert(contentsOf: moved, at: at + 1)
    }

    /// Whether any of the shapes `ids` is joined to others.
    func hasCombined(_ ids: Set<UUID>) -> Bool {
        shapeGroups.contains { group in group.count > 1 && group.contains { ids.contains(self[$0].id) } }
    }

    /// Lets the shapes `ids` go from those they are joined to, to draw on
    /// their own right in front of them; the first of a group lets all of
    /// it go.
    mutating func separateShapes(_ ids: Set<UUID>) {
        for group in shapeGroups.reversed() where group.count > 1 {
            let all = ids.contains(self[group[0]].id)
            let leaving = group.dropFirst().filter { all || ids.contains(self[$0].id) }
            guard let end = group.last, !leaving.isEmpty else { continue }
            var gone: [Effect] = []
            for index in leaving {
                var effect = self[index]
                effect.combining = .separate
                gone.append(effect)
                gone += self[shapeBlock(at: index)].dropFirst()
            }
            let blocks = leaving.map { shapeBlock(at: $0) }
            insert(contentsOf: gone, at: shapeBlock(at: end).upperBound + 1)
            for block in blocks.reversed() { removeSubrange(block) }
        }
    }

    // MARK: Paths

    /// Turns each combined shape with one of `ids` in it into paths of the
    /// outline it has at source time `time`: one for each outline, holes
    /// too, joined by Exclude so that they still draw as one. Returns the
    /// paths made, by their first; nothing for a shape that draws nothing.
    @discardableResult
    mutating func mergeShapes(_ ids: Set<UUID>, at time: CMTime) -> [UUID] {
        var made: [UUID] = []
        for group in shapeGroups.reversed() where group.count > 1 && group.contains(where: { ids.contains(self[$0].id) }) {
            let drawn = group.filter { self[$0].enabled }
            guard let first = drawn.first, let step = ShapeStep.combined(drawn.map { self[$0] }, animators: drawn.map { textAnimators(ofTextAt: $0) }, at: time, center: .zero) else { continue }
            let paths = self[first].paths(of: step.path, at: time, among: self)
            guard let head = paths.first else { continue }
            replaceShapes(at: group, with: paths)
            made.insert(head.id, at: 0)
        }
        return made
    }

    /// Why the shapes `ids` can't be divided; nil when they can.
    func whyNotDivided(_ ids: Set<UUID>) -> String? {
        if let why = whyNotCombined(ids) { return why }
        return hasCombined(ids) ? "Merge the combined shape first" : nil
    }

    /// Cuts the shapes `ids` along each other's outlines at source time
    /// `time`: each part becomes a path of its own, painted as the shape
    /// in front there was. Returns the paths made, by each part's first.
    @discardableResult
    mutating func divideShapes(_ ids: Set<UUID>, at time: CMTime) -> [UUID] {
        guard whyNotDivided(ids) == nil else { return [] }
        let picked = pickedShapes(ids)
        var parts: [(area: CGPath, look: Int)] = []
        for index in picked {
            guard let shape = ShapeStep(self[index], at: time, center: .zero, animators: textAnimators(ofTextAt: index))?.path else { continue }
            var rest = shape
            var cut: [(area: CGPath, look: Int)] = []
            for part in parts {
                let both = part.area.intersection(shape)
                guard Self.hasArea(both) else {
                    cut.append(part)
                    continue
                }
                let alone = part.area.subtracting(shape)
                if Self.hasArea(alone) { cut.append((alone, part.look)) }
                cut.append((both, index))
                rest = rest.subtracting(part.area)
            }
            parts = cut
            if Self.hasArea(rest) { parts.append((rest, index)) }
        }
        var made: [Effect] = [], heads: [UUID] = []
        // All placed as the first is, whose Position the clip turns about.
        let place = self[picked[0]].control(.shapePosition)
        for part in parts {
            var look = self[part.look]
            if let place, let own = look.controls.firstIndex(where: { $0.kind == .shapePosition }) {
                let id = look.controls[own].id
                look.controls[own] = place
                look.controls[own].id = id
            }
            for area in part.area.componentsSeparated() {
                let paths = look.paths(of: area, at: time, among: self + made)
                if let head = paths.first { heads.append(head.id) }
                made += paths
            }
        }
        guard !made.isEmpty else { return [] }
        replaceShapes(at: picked, with: made)
        return heads
    }

    /// Whether `area` is more than the sliver two outlines leave where
    /// they only touch.
    private static func hasArea(_ area: CGPath) -> Bool {
        let box = area.boundingBoxOfPath
        return !area.isEmpty && !box.isNull && box.width > 0.01 && box.height > 0.01
    }

    private func pickedShapes(_ ids: Set<UUID>) -> [Int] {
        indices.filter { ids.contains(self[$0].id) && EffectKind.combinableShapes.contains(self[$0].kind) }
    }

    private mutating func replaceShapes(at positions: [Int], with paths: [Effect]) {
        let blocks = positions.sorted().map { shapeBlock(at: $0) }
        guard let last = blocks.last else { return }
        insert(contentsOf: paths, at: last.upperBound + 1)
        for block in blocks.reversed() { removeSubrange(block) }
    }
}

private extension Effect {
    /// Paths of every outline of `area`, which is in pixels from the
    /// middle of the frame, painted and placed as this shape: the first
    /// draws, and the rest join it by Exclude.
    func paths(of area: CGPath, at time: CMTime, among stack: [Effect]) -> [Effect] {
        let offset = control(.shapePosition).flatMap { $0.enabled ? $0.values(at: time) : nil } ?? [0, 0]
        let back = CGVector(dx: -(offset.first ?? 0), dy: -(offset.count > 1 ? offset[1] : 0))
        var made: [Effect] = []
        for outline in FreePath.outlines(of: area, movedBy: back) {
            var path = self.path(outline, at: time)
            path.name = Effect.make(.path, among: stack + made).name
            path.enabled = true
            path.combining = made.isEmpty ? .separate : .exclude
            made.append(path)
        }
        return made
    }
}

extension EditingProject {
    /// Makes `change` to a clip's stack, and takes away the Keyframing
    /// effects whose shapes went with it.
    mutating func editShapes<Result>(ofClip clipID: UUID, in timelineID: UUID, _ change: (inout [Effect]) -> Result) -> Result? {
        var result: Result?
        editClip(clipID, in: timelineID) { result = change(&$0.effects) }
        removeOrphanedKeyframing(onClip: clipID, in: timelineID)
        return result
    }
}
