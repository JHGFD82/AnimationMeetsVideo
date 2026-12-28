import CoreMedia
import Foundation

/// Copies of a shape in patterns following the shape as it is edited, so a
/// pattern has the asset as the browser lists it (docs/browser.md,
/// "Shapes").
extension EditingProject {
    /// Brings what patterns hold of the project's shapes along after an
    /// edit, judged against the project as it was just before (`old`).
    ///
    /// A shape leads from a timeline that isn't a pattern: the original, or
    /// once that is deleted the first of its copies there. What was changed
    /// in it changes in each of its copies in a pattern, but for what the
    /// copy had of its own already: only what was still as in the original
    /// follows. Text whose words were changed in the pattern is a shape of
    /// its own. Where a shape is moved to stays the copy's own, but for
    /// moving one shape of several beside the others.
    ///
    /// Copies on other timelines are left alone, as is one in a pattern of a
    /// shape drawn in another: duplicating a pattern is how to vary it.
    ///
    /// Returns whether anything changed. Run it after edits only, not after
    /// undo, whose snapshots are already as they should be.
    @discardableResult
    mutating func followShapes(from old: EditingProject) -> Bool {
        guard id == old.id else { return false }
        var copies: [(timeline: UUID, clip: TimelineClip)] = []
        for timeline in timelines where timeline.isPattern {
            for clip in timeline.layers.flatMap(\.clips) where clip.source == .graphic && clip.copyOf != nil && clip.copyOf != clip.id {
                copies.append((timeline.id, clip))
            }
        }
        guard !copies.isEmpty else { return false }

        // Who led before the edit, and what they are now.
        var leaders: [ShapeFamily: TimelineClip] = [:], drawnInPatterns: Set<UUID> = [], before: [UUID: TimelineClip] = [:]
        for timeline in old.timelines {
            for clip in timeline.layers.flatMap(\.clips) {
                guard let family = clip.shapeFamily else { continue }
                if timeline.isPattern {
                    before[clip.id] = clip
                    if clip.id == family.original { drawnInPatterns.insert(clip.id) }
                } else if leaders[family] == nil || clip.id == family.original {
                    leaders[family] = clip
                }
            }
        }
        var now: [UUID: TimelineClip] = [:]
        for timeline in timelines where !timeline.isPattern {
            for clip in timeline.layers.flatMap(\.clips) where clip.source == .graphic { now[clip.id] = clip }
        }

        var changed = false
        for (timelineID, copy) in copies {
            // One made by this edit is as its original is.
            guard let family = before[copy.id]?.shapeFamily, !drawnInPatterns.contains(family.original),
                  let was = leaders[family], let leader = now[was.id], leader.effects != was.effects
            else { continue }
            let follower = ShapeFollower(old: was.effects, new: leader.effects, shift: CMTimeSubtract(copy.trimStart, leader.trimStart))
            let effects = follower.bringing(copy.effects)
            guard effects != copy.effects else { continue }
            editClip(copy.id, in: timelineID) { $0.effects = effects }
            changed = true
        }
        return changed
    }
}

/// A change to a shape's stack, from `old` to `new`, made to a copy of it.
private struct ShapeFollower {
    let old: [Effect]
    let new: [Effect]
    /// How much later the copy's source time is, for keyframes new to it.
    let shift: CMTime
    private let oldByID: [UUID: Effect]

    init(old: [Effect], new: [Effect], shift: CMTime) {
        self.old = old.filter(Self.follows)
        self.new = new.filter(Self.follows)
        self.shift = shift
        oldByID = Dictionary(self.old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether changes to it are the copy's too: the shapes and what is laid
    /// on them. Not a Transform, which says where the clip is, nor what
    /// points at something else of its own clip or timeline.
    private static func follows(_ effect: Effect) -> Bool {
        effect.kind != .transform && !effect.kind.isKeyframing && effect.missing == nil && effect.part == nil
            && effect.against == nil && effect.input == nil
    }

    func bringing(_ copy: [Effect]) -> [Effect] {
        // By the old effect's ID, which of the copy's it became.
        let pairs = self.pairs(with: copy)
        let places = Places(old: old, new: new, copy: pairs)
        var groups = Groups(old: old, copy: pairs)
        var followed: [UUID: Effect] = [:]
        // The shape as it now is, less what the copy took out.
        var stack: [Effect] = []
        for effect in new {
            guard let before = oldByID[effect.id] else {
                stack.append(fresh(effect, places: places, groups: &groups))
                continue
            }
            guard let mine = pairs[effect.id] else { continue }
            let brought = merged(mine, from: before, to: effect, places: places, groups: &groups)
            followed[mine.id] = brought
            stack.append(brought)
        }
        // Nothing came, went or changed places: the copy's order stays.
        if old.map(\.id) == new.map(\.id) { return copy.map { followed[$0.id] ?? $0 } }

        // What the copy has besides stays after what it was after.
        let paired = Set(pairs.values.map(\.id))
        var first: [Effect] = [], after: [UUID: [Effect]] = [:], last: UUID?
        for effect in copy {
            if followed[effect.id] != nil {
                last = effect.id
            } else if !paired.contains(effect.id) {
                if let last { after[last, default: []].append(effect) } else { first.append(effect) }
            }
        }
        var result = first + stack.flatMap { [$0] + (after[$0.id] ?? []) }
        let own = Set((first + after.values.flatMap { $0 }).map(\.id))
        if !own.isEmpty { result.settleShapeGroups(of: own) }
        return result
    }

    /// Pairs the shape's effects as they were with the copy's: those still
    /// alike first, then by order among their kind.
    private func pairs(with copy: [Effect]) -> [UUID: Effect] {
        var left = copy.filter(Self.follows), found: [UUID: Effect] = [:]
        for effect in old {
            guard let index = left.firstIndex(where: { isAlike($0, effect) }) else { continue }
            found[effect.id] = left.remove(at: index)
        }
        for effect in old where found[effect.id] == nil {
            guard let index = left.firstIndex(where: { $0.kind == effect.kind }) else { continue }
            found[effect.id] = left.remove(at: index)
        }
        return found
    }

    private func isAlike(_ a: Effect, _ b: Effect) -> Bool {
        a.kind == b.kind && a.enabled == b.enabled && a.text == b.text && a.vector == b.vector && a.controls.count == b.controls.count
            && a.controls.allSatisfy { mine in
                b.control(mine.kind).map { mine.enabled == $0.enabled && mine.choice == $0.choice && holdsTheSame(mine, $0) } ?? false
            }
    }

    /// The copy's effect with what changed from `before` to `after`, where
    /// it was still as `before`.
    private func merged(_ mine: Effect, from before: Effect, to after: Effect, places: Places, groups: inout Groups) -> Effect {
        var result = mine
        /// Takes a change to one part of it.
        func take<Part: Equatable>(_ part: WritableKeyPath<Effect, Part>) {
            if before[keyPath: part] != after[keyPath: part], mine[keyPath: part] == before[keyPath: part] {
                result[keyPath: part] = after[keyPath: part]
            }
        }
        // Another shape in its place, as a rectangle made a path is.
        guard before.kind == after.kind else {
            result = fresh(after, places: places, groups: &groups)
            result.id = mine.id
            return result
        }
        take(\.name)
        take(\.enabled)
        take(\.text)
        take(\.vector)
        if before.shapeGroup != after.shapeGroup {
            result.shapeGroup = groups.group(for: after.shapeGroup, was: before.shapeGroup, mine: mine.shapeGroup)
        }
        result.controls.removeAll { control in before.control(control.kind) != nil && after.control(control.kind) == nil }
        for control in after.controls {
            guard let was = before.control(control.kind) else {
                if result.control(control.kind) == nil { result.controls.append(fresh(control)) }
                continue
            }
            result.changeControl(control.kind) { merge(&$0, from: was, to: control, places: places, shape: before.id) }
        }
        return result
    }

    private func merge(_ mine: inout EffectControl, from before: EffectControl, to after: EffectControl, places: Places, shape: UUID) {
        func take<Part: Equatable>(_ part: WritableKeyPath<EffectControl, Part>) {
            if before[keyPath: part] != after[keyPath: part], mine[keyPath: part] == before[keyPath: part] {
                mine[keyPath: part] = after[keyPath: part]
            }
        }
        take(\.enabled)
        take(\.choice)
        take(\.linked)
        take(\.squircle)
        guard !holdsTheSame(before, after) else { return }
        if mine.kind == .shapePosition {
            // Held to the pattern's layout, it stays there.
            guard mine.holds.isEmpty, !places.movedAsOne else { return }
            if let offset = places.offset, !after.number.isAnimated {
                mine.number = AnimatedValue(ComponentValue(values: zip(after.number.value.values, offset).map { $0 + $1 }))
                return
            }
        }
        guard holdsTheSame(mine, before) else { return }
        // As its own keyframes were from the shape's.
        let delta = mine.number.keyframes.first.flatMap { own in
            before.number.keyframes.first.map { CMTimeSubtract(own.time, $0.time) }
        }
        mine.number = Self.settled(after.number).shifted(by: delta ?? shift)
        mine.paint = after.paint
        mine.closed = after.closed
        // The points the layout held may be others now.
        mine.releaseJoins()
        mine.pointIDs = []
    }

    /// An effect the shape has now, for the copy.
    private func fresh(_ effect: Effect, places: Places, groups: inout Groups) -> Effect {
        var copy = effect.withoutJoins().duplicated()
        copy.controls = copy.controls.map { fresh($0) }
        copy.shapeGroup = groups.group(for: effect.shapeGroup, was: nil, mine: nil)
        if let offset = places.offset {
            copy.changeControl(.shapePosition) { position in
                position.number.mapValues { ComponentValue(values: zip($0.values, offset).map { $0 + $1 }) }
            }
        }
        return copy
    }

    private func fresh(_ control: EffectControl) -> EffectControl {
        var copy = control
        copy.id = UUID()
        copy.releaseJoins()
        copy.pointIDs = []
        copy.holds = []
        copy.number = Self.settled(control.number).shifted(by: shift)
        return copy
    }

    /// Whether two controls draw alike, their keyframes at the same times
    /// from the first on.
    private func holdsTheSame(_ a: EffectControl, _ b: EffectControl) -> Bool {
        guard a.paint == b.paint, a.closed == b.closed else { return false }
        let mine = a.number.keyframes, theirs = b.number.keyframes
        guard mine.count == theirs.count else { return false }
        guard let first = mine.first, let other = theirs.first else { return a.number.value == b.number.value }
        return zip(mine, theirs).allSatisfy { m, t in
            let apart = CMTimeSubtract(m.time, first.time).seconds - CMTimeSubtract(t.time, other.time).seconds
            return abs(apart) < 0.0001 && m.value == t.value && m.easeIn == t.easeIn && m.easeOut == t.easeOut && m.hold == t.hold
        }
    }

    /// Keyframes a Keyframing effect made, as if set by hand: the effect
    /// itself stays with the shape.
    private static func settled(_ number: AnimatedValue<ComponentValue>) -> AnimatedValue<ComponentValue> {
        AnimatedValue(number.value, keyframes: number.keyframes.map { keyframe in
            var own = keyframe
            own.generatedBy = nil
            return own
        })
    }
}

/// Where the copy's shapes are beside the shape's own.
private struct Places {
    /// Whether the edit moved every shape alike, which places the clip and
    /// changes nothing about the shape.
    let movedAsOne: Bool
    /// How far all of the copy's shapes are from the shape's as they were;
    /// nil when they were moved apart, or move by keyframes.
    let offset: [Double]?

    init(old: [Effect], new: [Effect], copy: [UUID: Effect]) {
        let before = Self.positions(old), after = Self.positions(new)
        let isWhole = Set(before.keys) == Set(after.keys)
        movedAsOne = isWhole && Self.apart(after, from: before).map { $0.contains { abs($0) > 0 } } ?? false
        offset = Self.apart(Self.positions(copy.compactMap { id, mine in
            var named = mine
            named.id = id
            return named
        }), from: before)
    }

    /// Each shape's Position, nil for one with keyframes.
    private static func positions(_ effects: [Effect]) -> [UUID: [Double]?] {
        var found: [UUID: [Double]?] = [:]
        for effect in effects {
            guard let position = effect.control(.shapePosition) else { continue }
            found[effect.id] = .some(position.number.isAnimated ? nil : position.number.value.values)
        }
        return found
    }

    /// How far each of `these` is from its own of `those`, when that is the
    /// same for all in both.
    private static func apart(_ these: [UUID: [Double]?], from those: [UUID: [Double]?]) -> [Double]? {
        var common: [Double]?
        for (id, place) in these {
            guard let there = those[id] else { continue }
            guard let place, let there, place.count == there.count else { return nil }
            let gap = zip(place, there).map { $0 - $1 }
            if let common, zip(common, gap).contains(where: { abs($0 - $1) > 0.001 }) { return nil }
            common = common ?? gap
        }
        return common
    }
}

/// The copy's groups for the shape's: a copy's group is another one, with
/// an ID of its own.
private struct Groups {
    private var mine: [UUID: ShapeGroup] = [:]

    init(old: [Effect], copy: [UUID: Effect]) {
        for effect in old {
            guard let theirs = effect.shapeGroup, let group = copy[effect.id]?.shapeGroup else { continue }
            mine[theirs.id] = mine[theirs.id] ?? group
        }
    }

    /// The group for a shape of the copy whose own is now in `group`.
    mutating func group(for group: ShapeGroup?, was: ShapeGroup?, mine own: ShapeGroup?) -> ShapeGroup? {
        guard let group else { return nil }
        // Renamed: so is the copy's, unless it has a name of its own.
        if group.id == was?.id {
            guard let own, own.name == was?.name else { return own }
            return ShapeGroup(id: own.id, name: group.name)
        }
        let made = mine[group.id] ?? ShapeGroup(name: group.name)
        mine[group.id] = made
        return made
    }
}
