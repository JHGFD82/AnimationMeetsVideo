import CoreMedia
import Foundation

// Groups of shapes in a clip (see docs/shape-designer.md, "Groups"). A
// group is a mark its shapes share, not an effect of its own: they stay in
// the clip's list of effects, next to each other, so everything that finds
// an effect or walks them all finds them. What a shape in front cuts, it
// cuts out of each of them, and each keeps its own fill and stroke.

/// The group a shape is in, the same on every shape of it.
struct ShapeGroup: Equatable, Hashable, Sendable {
    var id = UUID()
    var name: String
}

/// Shapes next to each other that a shape in front of them joins alike.
struct ShapeRun: Equatable {
    /// Nil for shapes in no group, which are one outline.
    var group: UUID?
    /// The outlines, from the back: each a shape and those joined to it.
    var outlines: [[Int]]
    /// For a group, the shapes in front that cut each of its outlines.
    var cutters: [Int] = []

    /// The shapes the outlines are of.
    var own: [Int] { outlines.flatMap { $0 } }
}

/// Where shapes that are moved go among the groups.
enum ShapeGroupPlace: Equatable {
    /// Between two shapes of a group, into it; beside their own, they stay
    /// in it; elsewhere, out of it. A group moved whole stays one.
    case automatic
    case into(UUID)
    /// Out of any group they aren't the whole of.
    case outside
}

extension ShapeCombining {
    /// Whether a shape can join a group so: what cuts can cut each shape of
    /// it, while one outline of them all couldn't keep their fills.
    var joinsGroups: Bool { self == .subtract || self == .intersect }

    static let groupRefusal = "A group\u{2019}s shapes keep their own fills, so only Subtract and Intersect work on one"
}

extension [Effect] {
    private func isShape(_ index: Int) -> Bool { EffectKind.combinableShapes.contains(self[index].kind) }

    /// The combinable shapes from the back, by what draws them. What draws
    /// or changes the picture between two shapes keeps them apart, since it
    /// has worked on the first alone; what is turned off, and Keyframing
    /// effects, which draw nothing, don't, nor do the Text Animators and
    /// Behaviors of text among them.
    /// A shape turned off keeps its place: those joined to it don't jump
    /// to the shape above.
    var shapeRuns: [ShapeRun] {
        var runs: [ShapeRun] = []
        /// Whether the next shape can join the last run, and its last outline.
        var isOpen = false, joinsLast = false
        for (index, effect) in enumerated() {
            let group = effect.shapeGroup?.id
            let goesOn = isOpen && !runs.isEmpty && runs[runs.count - 1].group == group
            if effect.isCombinableShape {
                let joins = effect.combining != .separate
                if let group {
                    if goesOn, runs[runs.count - 1].cutters.isEmpty {
                        if joins, joinsLast, let last = runs[runs.count - 1].outlines.indices.last {
                            runs[runs.count - 1].outlines[last].append(index)
                        } else {
                            runs[runs.count - 1].outlines.append([index])
                        }
                    } else {
                        runs.append(ShapeRun(group: group, outlines: [[index]]))
                    }
                } else if joins, goesOn {
                    runs[runs.count - 1].outlines[0].append(index)
                } else if isOpen, runs.last?.group != nil, effect.combining.joinsGroups {
                    runs[runs.count - 1].cutters.append(index)
                } else {
                    runs.append(ShapeRun(group: nil, outlines: [[index]]))
                }
                isOpen = true
                joinsLast = true
            } else if goesOn, group != nil {
                // An open path of the group, which nothing cuts.
                joinsLast = false
            } else if effect.enabled, !effect.kind.isKeyframing, !effect.kind.animatesText {
                isOpen = false
            }
        }
        return runs
    }

    /// The shapes of each outline drawn, by the one of them that paints it.
    /// A shape that cuts a group draws nothing itself, not even while all
    /// of the group is turned off.
    var drawnOutlines: [Int: [Int]] {
        var drawn: [Int: [Int]] = [:]
        for run in shapeRuns {
            let cutters = run.cutters.filter { self[$0].enabled }
            for outline in run.outlines {
                let own = outline.filter { self[$0].enabled }
                if let first = own.first { drawn[first] = own + cutters }
            }
        }
        return drawn
    }

    // MARK: The groups

    /// The shapes in the group `id`, from the back.
    func shapes(inGroup id: UUID) -> [Effect] { filter { $0.shapeGroup?.id == id } }

    /// The groups all of whose shapes are in `ids`.
    func wholeShapeGroups(in ids: Set<UUID>) -> Set<UUID> {
        let touched = Set(compactMap { ids.contains($0.id) ? $0.shapeGroup?.id : nil })
        return touched.filter { group in shapes(inGroup: group).allSatisfy { ids.contains($0.id) } }
    }

    /// `ids` with the rest of the group of each.
    func withShapeGroups(_ ids: Set<UUID>) -> Set<UUID> {
        let groups = Set(compactMap { ids.contains($0.id) ? $0.shapeGroup?.id : nil })
        return ids.union(filter { $0.shapeGroup.map { groups.contains($0.id) } ?? false }.map(\.id))
    }

    /// A name no group here has yet: "Group 1", "Group 2".
    var nextShapeGroupName: String {
        let taken = Set(compactMap { $0.shapeGroup?.name })
        return "Group \((1...).first { !taken.contains("Group \($0)") } ?? 1)"
    }

    /// Why the shapes `ids` can't be made a group, in words for a button's
    /// help; nil when they can.
    func whyNotGrouped(_ ids: Set<UUID>) -> String? {
        let picked = indices.filter { ids.contains(self[$0].id) && isShape($0) }
        guard picked.count >= 2, let first = picked.first, let last = picked.last else { return "Pick two or more shapes first: Command-click adds one" }
        let places = Set(picked)
        if let group = self[first].shapeGroup?.id, Set(indices.filter { self[$0].shapeGroup?.id == group }) == places { return "These are a group already" }
        for run in shapeRuns {
            if !run.cutters.isEmpty, !places.isDisjoint(with: run.own + run.cutters) {
                return "One of these cuts a group, or is in one that is cut. Separate or merge them first"
            }
            for outline in run.outlines where !places.isDisjoint(with: outline) && !places.isSuperset(of: outline) {
                return "Pick all the shapes of a combined one"
            }
        }
        if let between = self[first...last].first(where: { $0.enabled && !$0.kind.drawsShape && !$0.kind.isKeyframing && !$0.kind.animatesText }) {
            return "\u{201C}\(between.displayName)\u{201D} is between the shapes. Move it below them first"
        }
        return nil
    }

    /// Makes the shapes `ids` one group, where the one in front is. Shapes
    /// that were in others leave them.
    mutating func groupShapes(_ ids: Set<UUID>) {
        guard whyNotGrouped(ids) == nil else { return }
        // One that had nothing behind it to join would now have.
        for run in shapeRuns {
            for outline in run.outlines { if let head = outline.first, ids.contains(self[head].id), self[head].combining != .separate { self[head].combining = .separate } }
        }
        let group = ShapeGroup(name: nextShapeGroupName)
        let order = indices.filter(isShape).map { self[$0].id }
        guard let front = order.lastIndex(where: ids.contains) else { return }
        moveShapes(ids, toGap: front + 1, .outside)
        for index in indices where ids.contains(self[index].id) && isShape(index) { self[index].shapeGroup = group }
    }

    /// Why the shapes `ids` can't leave their groups; nil when they can.
    func whyNotUngrouped(_ ids: Set<UUID>) -> String? {
        guard contains(where: { ids.contains($0.id) && $0.shapeGroup != nil }) else { return "Pick a group first" }
        let whole = wholeShapeGroups(in: ids)
        if shapeRuns.contains(where: { !$0.cutters.isEmpty && $0.group.map(whole.contains) == true }) {
            return "A shape is cut out of the group. Separate or merge them first"
        }
        return nil
    }

    /// Undoes each group picked whole, its shapes staying where they are,
    /// and takes other shapes out of theirs, to right in front of it.
    mutating func ungroupShapes(_ ids: Set<UUID>) {
        guard whyNotUngrouped(ids) == nil else { return }
        let whole = wholeShapeGroups(in: ids)
        for index in indices where self[index].shapeGroup.map({ whole.contains($0.id) }) == true { self[index].shapeGroup = nil }
        for group in Set(compactMap { ids.contains($0.id) ? $0.shapeGroup?.id : nil }) {
            guard let run = shapeRuns.last(where: { $0.group == group }) else { continue }
            // Those of one outline go together.
            var leaving = Set(shapes(inGroup: group).map(\.id)).intersection(ids)
            for outline in run.outlines where outline.contains(where: { leaving.contains(self[$0].id) }) { leaving.formUnion(outline.map { self[$0].id }) }
            let last = Swift.max(run.cutters.last ?? 0, lastIndex { $0.shapeGroup?.id == group } ?? 0)
            moveShapes(leaving, toGap: self[...last].indices.filter(isShape).count, .outside)
        }
    }

    // MARK: Staying in one

    /// Settles which groups the shapes `ids` are in where they now are.
    mutating func settleShapeGroups(of ids: Set<UUID>, _ place: ShapeGroupPlace = .automatic) {
        let moved = indices.filter { ids.contains(self[$0].id) && isShape($0) }
        guard !moved.isEmpty, place != .automatic || contains(where: { $0.shapeGroup != nil }) else { return }
        if case .into(let id) = place {
            guard let group = shapes(inGroup: id).first?.shapeGroup else { return }
            for index in moved { self[index].shapeGroup = group }
            return
        }
        let whole = wholeShapeGroups(in: ids)
        for index in moved {
            let behind = self[..<index].last { !ids.contains($0.id) && EffectKind.combinableShapes.contains($0.kind) }?.shapeGroup
            let ahead = self[index...].first { !ids.contains($0.id) && EffectKind.combinableShapes.contains($0.kind) }?.shapeGroup
            if place == .automatic, let behind, behind.id == ahead?.id {
                self[index].shapeGroup = behind
            } else if let own = self[index].shapeGroup, !whole.contains(own.id), place == .outside || own.id != behind?.id && own.id != ahead?.id {
                self[index].shapeGroup = nil
            }
        }
    }

    /// `gap` (`moveShapes`) moved on past a group it is inside of, unless
    /// some of the shapes `ids` are of that group.
    func gap(_ gap: Int, clearOfGroupsFor ids: Set<UUID>, forward: Bool) -> Int {
        let shapes = filter { EffectKind.combinableShapes.contains($0.kind) }
        var gap = gap
        while gap > 0, gap < shapes.count, let group = shapes[gap].shapeGroup?.id, shapes[gap - 1].shapeGroup?.id == group,
              !shapes.contains(where: { ids.contains($0.id) && $0.shapeGroup?.id == group }) {
            gap += forward ? 1 : -1
        }
        return gap
    }
}

extension TimelineClip {
    /// This clip with the shapes `ids` moved as `id` was since `before`, at
    /// source time `time`: what is dragged takes those picked with it. One
    /// whose Position a Keyframing effect writes stays.
    func movingShapes(_ ids: Set<UUID>, with id: UUID, since before: TimelineClip, at time: CMTime) -> TimelineClip {
        func place(_ clip: TimelineClip) -> [Double] {
            clip.effect(id: id)?.control(.shapePosition).flatMap { $0.enabled ? $0.values(at: time) : nil } ?? [0, 0]
        }
        let from = place(before), to = place(self)
        guard from.count == 2, to.count == 2, from != to else { return self }
        var result = self
        for index in result.effects.indices where result.effects[index].id != id && ids.contains(result.effects[index].id) {
            let effect = result.effects[index]
            guard EffectKind.combinableShapes.contains(effect.kind) else { continue }
            if let control = effect.control(.shapePosition) {
                let target = KeyframingTarget.control(effectID: effect.id, controlID: control.id)
                if effects.contains(where: { $0.keyframing?.target == target }) { continue }
            } else {
                result.effects[index].addControl(.shapePosition)
            }
            result.effects[index].changeControl(.shapePosition) { control in
                let now = control.enabled ? control.values(at: time) : [0, 0]
                control.enabled = true
                for part in 0..<2 where to[part] != from[part] && now.indices.contains(part) {
                    // Without what adding fractions leaves behind.
                    control.setComponent(part, to: ((now[part] + to[part] - from[part]) * 1000).rounded() / 1000, at: time)
                }
            }
        }
        return result
    }
}

extension EditingProject {
    /// Puts a copy of each of the shapes `ids` right in front of it, and of
    /// a group picked whole, one group in front of it and of what cuts it,
    /// with those of them picked too. Returns the copies.
    mutating func duplicateShapes(_ ids: Set<UUID>, ofClip clipID: UUID, in timelineID: UUID) -> [UUID] {
        guard let stack = clipAndLayer(clipID, in: timelineID)?.clip.effects else { return [] }
        var made: Set<UUID> = [], done: Set<UUID> = []
        for group in stack.wholeShapeGroups(in: ids) {
            guard let now = clipAndLayer(clipID, in: timelineID)?.clip.effects, let last = now.lastIndex(where: { $0.shapeGroup?.id == group }) else { continue }
            let cutters = now.shapeRuns.last { $0.group == group }?.cutters ?? []
            let copied = Set(now.shapes(inGroup: group).map(\.id)).union(cutters.map { now[$0].id }.filter(ids.contains))
            let end = now.shapeBlock(at: Swift.max(last, cutters.last ?? 0)).upperBound
            guard let bundle = bundle(ofEffects: now.withShapeBlocks(copied), fromClip: clipID, in: timelineID) else { continue }
            made.formUnion(paste(bundle, ontoClip: clipID, in: timelineID, at: end + 1))
            done.formUnion(copied)
        }
        for id in stack.map(\.id) where ids.contains(id) && !done.contains(id) {
            if let copy = duplicateShape(id, ofClip: clipID, in: timelineID) { made.insert(copy) }
        }
        return clipAndLayer(clipID, in: timelineID)?.clip.designedShapes.map(\.id).filter(made.contains) ?? []
    }
}
