import CoreGraphics
import CoreMedia
import Foundation

/// The Shape Designer's pathfinder, on shapes picked together in one stack
/// (see docs/shape-designer.md, "Combining"). Combining keeps every shape,
/// joined as each frame is drawn; merging and dividing make paths of what
/// is drawn at one moment.
extension [Effect] {
    /// Why the shapes `ids` can't be joined, by `combining` or, for nil, in
    /// any way, in words for a button's help; nil when they can.
    func whyNotCombined(_ ids: Set<UUID>, by combining: ShapeCombining? = nil) -> String? {
        let picked = pickedShapes(ids)
        guard picked.count >= 2 else { return "Pick two or more shapes first: Command-click adds one" }
        guard let base = combiningBase(of: picked) else { return "Close the open path first: it has no inside to combine" }
        let runs = shapeRuns
        // An open path in a group picked whole stays as it is.
        if picked.contains(where: { !self[$0].isCombinableShape && !(base.group != nil && self[$0].shapeGroup?.id == base.group) }) {
            return "Close the open path first: it has no inside to combine"
        }
        if let group = base.group {
            if !Set(picked).isSuperset(of: base.outlines), !Set(picked).isDisjoint(with: base.outlines) {
                return "Pick the whole group, by its row in the list, to cut it"
            }
            if !picked.contains(where: { self[$0].shapeGroup?.id != group }) { return "Pick a shape in front of the group too" }
            if let combining, !combining.joinsGroups { return ShapeCombining.groupRefusal }
        }
        for index in picked where !base.all.contains(index) && self[index].isCombinableShape {
            guard let run = runs.first(where: { $0.own.contains(index) || $0.cutters.contains(index) }),
                  let outline = run.outlines.first(where: { $0.contains(index) }), base.isInside || run.group == nil
            else { return "A group can only be combined with shapes in front of it. Send it behind them first" }
            guard Set(outline).isSubset(of: picked) else {
                return "Merge the combined shape in front first, or pick all of its shapes"
            }
            if let between = self[base.end..<index].dropFirst().first(where: { $0.enabled && !$0.kind.drawsShape && !$0.kind.isKeyframing && !$0.kind.animatesText }) {
                return "\u{201C}\(between.displayName)\u{201D} is between the shapes. Move it below them first"
            }
        }
        return nil
    }

    /// What the shapes at `picked` join: the outline of the one at the back
    /// or, with others picked than those of its group, all of the group.
    private func combiningBase(of picked: [Int]) -> (all: [Int], outlines: [Int], end: Int, group: UUID?, isInside: Bool)? {
        // From the first with an inside, in a group that may have others.
        guard let first = picked.first(where: { self[$0].isCombinableShape }),
              let run = shapeRuns.first(where: { $0.own.contains(first) || $0.cutters.contains(first) })
        else { return nil }
        let inside = run.group != nil && picked.allSatisfy { self[$0].shapeGroup?.id == run.group }
        if let group = run.group, !inside {
            let all = run.own + run.cutters
            let last = lastIndex { $0.shapeGroup?.id == group } ?? 0
            return (all, run.own, Swift.max(all.last ?? 0, last), group, false)
        }
        guard let outline = run.outlines.first(where: { $0.contains(first) }), let end = outline.last else { return nil }
        return (outline, outline, end, nil, inside)
    }

    /// Joins the shapes `ids` to the one drawn first of them, or to each of
    /// its group. Those joined go right below it in the stack, in the order
    /// they were in.
    mutating func combineShapes(_ ids: Set<UUID>, by combining: ShapeCombining) {
        guard combining != .separate, whyNotCombined(ids, by: combining) == nil else { return }
        let picked = pickedShapes(ids)
        guard let base = combiningBase(of: picked) else { return }
        var moved: [Effect] = []
        for index in picked.dropFirst() where base.group == nil || self[index].shapeGroup?.id != base.group {
            self[index].combining = combining
            if !base.all.contains(index) { moved += self[shapeBlock(at: index)] }
        }
        let after = self[shapeBlock(at: base.end).upperBound].id
        removeAll { effect in moved.contains { $0.id == effect.id } }
        guard let at = index(of: after) else { return }
        insert(contentsOf: moved, at: at + 1)
    }

    /// Whether any of the shapes `ids` is joined to others.
    func hasCombined(_ ids: Set<UUID>) -> Bool {
        shapeRuns.contains { run in
            let cuts = !run.cutters.isEmpty && (run.own + run.cutters).contains { ids.contains(self[$0].id) }
            return cuts || run.outlines.contains { outline in outline.count > 1 && outline.contains { ids.contains(self[$0].id) } }
        }
    }

    /// Lets the shapes `ids` go from those they are joined to, to draw on
    /// their own right in front of them; the first of a group lets all of
    /// it go. A group picked whole lets go of what cuts it, and once
    /// nothing does, of what is joined in it.
    mutating func separateShapes(_ ids: Set<UUID>) {
        for run in shapeRuns.reversed() {
            if let end = run.cutters.last {
                let all = run.own.allSatisfy { ids.contains(self[$0].id) }
                release(run.cutters.filter { all || ids.contains(self[$0].id) }, to: end)
                if all { continue }
            }
            for outline in run.outlines.reversed() where outline.count > 1 {
                let all = ids.contains(self[outline[0]].id)
                release(outline.dropFirst().filter { all || ids.contains(self[$0].id) }, to: outline[outline.count - 1])
            }
        }
    }

    /// Makes the shapes at `leaving` separate, in front of the one at `end`.
    private mutating func release(_ leaving: [Int], to end: Int) {
        guard !leaving.isEmpty else { return }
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

    // MARK: Paths

    /// Turns each combined shape with one of `ids` in it into paths of the
    /// outline it has at source time `time`: one for each outline, holes
    /// too, joined by Exclude so that they still draw as one. A group that
    /// is cut has each of its shapes made paths, in the group still, and
    /// what cut them goes. Returns the paths made, by their first; nothing
    /// for a shape that draws nothing.
    @discardableResult
    mutating func mergeShapes(_ ids: Set<UUID>, at time: CMTime) -> [UUID] {
        var made: [UUID] = []
        for run in shapeRuns.reversed() {
            let cutters = run.cutters.filter { self[$0].enabled }
            let isCut = !run.cutters.isEmpty && (run.own + run.cutters).contains { ids.contains(self[$0].id) }
            let merged = run.outlines.filter { outline in isCut || outline.count > 1 && outline.contains { ids.contains(self[$0].id) } }
            var paths: [(outline: [Int], paths: [Effect])] = []
            for outline in merged {
                // One turned off is cut too, and stays off.
                let shown = outline.filter { self[$0].enabled }, drawn = (shown.isEmpty ? outline : shown) + cutters
                if shown.isEmpty, !isCut { continue }
                guard let step = ShapeStep.combined(drawn.map { self[$0] }, animators: drawn.map { textAnimators(ofTextAt: $0) }, at: time, center: .zero) else { continue }
                var parts = self[drawn[0]].paths(of: step.path, at: time, among: self + paths.flatMap(\.paths))
                if shown.isEmpty { for index in parts.indices { parts[index].enabled = false } }
                // Nothing left of it: in a group it goes, alone it stays.
                if !parts.isEmpty || isCut { paths.append((outline, parts)) }
            }
            guard paths.contains(where: { !$0.paths.isEmpty }) else { continue }
            if isCut { for block in run.cutters.map({ shapeBlock(at: $0) }).reversed() { removeSubrange(block) } }
            for one in paths.reversed() { replaceShapes(at: one.outline, with: one.paths) }
            made.insert(contentsOf: paths.compactMap { $0.paths.first?.id }, at: 0)
        }
        return made
    }

    /// Why the shapes `ids` can't be divided; nil when they can.
    func whyNotDivided(_ ids: Set<UUID>) -> String? {
        if let why = whyNotCombined(ids) { return why }
        if combiningBase(of: pickedShapes(ids))?.group != nil { return "Ungroup the shapes first, or pick only shapes of one group" }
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
