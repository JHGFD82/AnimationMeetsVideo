import CoreGraphics
import CoreMedia
import Foundation

/// What a shape does to the shapes right behind it, which the stack lists
/// right above it (its Combine setting; see docs/shape-designer.md,
/// "Combining"): nothing, or it joins them in one outline, which the first
/// of them fills and strokes. Worked out as each frame is drawn, so every
/// shape in it stays one that can be moved, changed and keyframed.
enum ShapeCombining: String, CaseIterable, Identifiable, Sendable {
    case separate, unite, subtract, intersect, exclude

    var id: Self { self }

    var name: String {
        switch self {
        case .separate: "Separate"
        case .unite: "Unite"
        case .subtract: "Subtract"
        case .intersect: "Intersect"
        case .exclude: "Exclude"
        }
    }

    var help: String {
        switch self {
        case .separate: "Draw each shape on its own again"
        case .unite: "Join the shapes into one outline"
        case .subtract: "Cut the shapes in front out of the one at the back"
        case .intersect: "Keep only where the shapes overlap"
        case .exclude: "Join the shapes, with a hole where they overlap"
        }
    }

    /// Those that join shapes.
    static let joining: [ShapeCombining] = [.unite, .subtract, .intersect, .exclude]

    /// `outline` with `other` joined to it.
    func applied(to outline: CGPath, _ other: CGPath) -> CGPath {
        switch self {
        case .separate: outline
        case .unite: outline.union(other)
        case .subtract: outline.subtracting(other)
        case .intersect: outline.intersection(other)
        case .exclude: outline.symmetricDifference(other)
        }
    }
}

extension EffectKind {
    /// The shapes with one outline, which the Shape tool and the pen draw.
    static let drawnShapes: Set<EffectKind> = [.rectangle, .ellipse, .polygon, .star, .path]

    /// What has a Combine setting: those shapes, and text, whose outline is
    /// its letters'.
    static let combinableShapes = drawnShapes.union([.text])
}

extension Effect {
    /// Whether it has an inside to combine: an open path has none, and
    /// draws on its own until it is closed.
    var isCombinableShape: Bool {
        EffectKind.combinableShapes.contains(kind) && (kind != .path || control(.path)?.closed == true)
    }

    var combining: ShapeCombining {
        get {
            guard isCombinableShape, let control = control(.shapeCombine), control.enabled else { return .separate }
            return control.choice.flatMap(ShapeCombining.init(rawValue:)) ?? .separate
        }
        set {
            guard EffectKind.combinableShapes.contains(kind) else { return }
            addControl(.shapeCombine)
            changeControl(.shapeCombine) {
                $0.enabled = true
                $0.choice = newValue.rawValue
            }
        }
    }
}

extension [Effect] {
    /// The combinable shapes, top of the stack first, each with those
    /// joined to it. What draws or changes the picture between two shapes
    /// keeps them apart, since it has worked on the first alone; what is
    /// turned off, and Keyframing effects, which draw nothing, don't, nor
    /// do the Text Animators and Behaviors of text among them.
    /// A shape turned off keeps its place: those joined to it don't jump
    /// to the shape above.
    var shapeGroups: [[Int]] {
        var groups: [[Int]] = []
        var isOpen = false
        for (index, effect) in enumerated() {
            if effect.isCombinableShape {
                if isOpen, effect.combining != .separate {
                    groups[groups.count - 1].append(index)
                } else {
                    groups.append([index])
                    isOpen = true
                }
            } else if effect.enabled, !effect.kind.isKeyframing, !effect.kind.animatesText {
                isOpen = false
            }
        }
        return groups
    }

    /// The shape at `index` with what belongs to it in the stack: for text,
    /// the Text Animators and Behaviors below it, which go where it goes.
    func shapeBlock(at index: Int) -> ClosedRange<Int> {
        guard self[index].kind == .text, let last = textAnimators(ofTextAt: index).last, let end = self.index(of: last.id) else { return index...index }
        return index...end
    }

    /// The shapes `ids` and what belongs to them (`shapeBlock`).
    func withShapeBlocks(_ ids: Set<UUID>) -> Set<UUID> {
        ids.union(indices.filter { ids.contains(self[$0].id) }.flatMap { self[shapeBlock(at: $0)].map(\.id) })
    }

    /// The shapes drawn as one with the one at `index`, by the first of
    /// them that is turned on: that one's index and all of theirs. Nil for
    /// one that draws on its own.
    func drawnGroup(ofShapeAt index: Int) -> (base: Int, members: [Int])? {
        guard indices.contains(index), self[index].isCombinableShape else { return nil }
        guard let group = shapeGroups.first(where: { $0.contains(index) }) else { return nil }
        let drawn = group.filter { self[$0].enabled }
        guard drawn.count > 1, let base = drawn.first else { return nil }
        return (base, drawn)
    }

    /// Whether another shape, which it is joined to, fills and strokes it.
    func isPainted(byAnother effect: Effect) -> Bool {
        guard effect.combining != .separate, let index = index(of: effect.id), let group = drawnGroup(ofShapeAt: index) else { return false }
        return group.base != index
    }

    /// How the shape `effect` joins others, for a note by its settings;
    /// nil for one set to Separate.
    func combiningNote(for effect: Effect) -> String? {
        guard effect.combining != .separate, let index = index(of: effect.id) else { return nil }
        guard let group = drawnGroup(ofShapeAt: index), group.base != index else {
            return effect.enabled ? "There is no shape right behind it to combine with, so it draws on its own." : nil
        }
        return "Joined to \u{201C}\(self[group.base].displayName)\u{201D}, whose fill and stroke they share."
    }
}
