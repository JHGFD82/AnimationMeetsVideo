import AppKit
import CoreMedia
import SwiftUI

/// What the Shape Designer does to the shapes picked in it: the same from
/// its toolbar, its list's right-click menu, the Shape menu in the menu bar,
/// the keys and VoiceOver.
@MainActor
struct ShapeDesignActions {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let canvas: ViewerCanvasState
    let effects: EffectsPanelState

    var clip: TimelineClip? { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }
    var stack: [Effect] { clip?.effects ?? [] }
    /// From back to front.
    var shapes: [Effect] { clip?.designedShapes ?? [] }
    var picked: Set<UUID> { canvas.shapePicks.items }

    // MARK: Picking

    /// Picks `ids`, from back to front: the front one's settings show.
    func pick(_ ids: [UUID]) {
        canvas.shapePicks.clear()
        canvas.shapePicks.selectAll(in: ids)
        effects.select(effect: ids.last)
    }

    func selectAll() { pick(shapes.map(\.id)) }

    /// A click on nothing, in a list or on the picture: with none picked, no
    /// settings and no handles show. One with Command or Shift, meant to add
    /// to those picked, leaves them.
    func deselect() {
        guard ClickKeys.current.isDisjoint(with: [.command, .shift]) else { return }
        pick([])
    }

    // MARK: Editing

    /// Makes `change` to the clip's stack, at the playhead, as one step
    /// called `name`, and picks what it returns.
    func edit(_ name: String, _ change: (inout [Effect], CMTime) -> Set<UUID>) {
        let time = hud.sourceTime(of: key, followingPlay: false)
        // In the stack's new order, which the views have only once they are
        // drawn again.
        var left: [UUID]?
        hud.history?.nameNextStep(name)
        hud.onEdit { project in
            left = project.editShapes(ofClip: key.clipID, in: key.timelineID) { stack in
                let ids = change(&stack, time)
                return stack.map(\.id).filter(ids.contains)
            }
        }
        if let left, !left.isEmpty { pick(left) }
    }

    /// What acting on the shape `id` acts on: all those picked, if it is one.
    func acted(on id: UUID) -> Set<UUID> { picked.contains(id) ? picked : [id] }

    func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        hud.history?.nameNextStep(ids.count > 1 ? "Delete Shapes" : "Delete Shape")
        hud.onEdit { project in
            let all = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effects.withShapeBlocks(ids) ?? ids
            for id in all { project.removeEffect(id, fromClip: key.clipID, in: key.timelineID) }
        }
    }

    /// Adds text in front of the shapes and picks it.
    func addText() {
        var added: UUID?
        hud.history?.nameNextStep("Add Text")
        hud.onEdit { added = $0.addEffect(.text, toClip: key.clipID, in: key.timelineID) }
        if let added { pick([added]) }
    }

    /// Puts a copy right in front of each, or of a group picked whole, and
    /// picks the copies.
    func duplicate(_ ids: Set<UUID>) {
        var made: [UUID] = []
        hud.history?.nameNextStep(ids.count > 1 ? "Duplicate Shapes" : "Duplicate Shape")
        guard shapes.contains(where: { ids.contains($0.id) }) else { return }
        hud.onEdit { made = $0.duplicateShapes(ids, ofClip: key.clipID, in: key.timelineID) }
        if !made.isEmpty { pick(made) }
    }

    func copy(_ ids: Set<UUID>) {
        guard let bundle = hud.project.bundle(ofEffects: stack.withShapeBlocks(ids), fromClip: key.clipID, in: key.timelineID) else { return }
        EditorClipboard.shared.copy(effects: bundle)
    }

    func cut(_ ids: Set<UUID>) {
        copy(ids)
        remove(ids)
    }

    /// The shapes copied last, here or in the effects panel, or those of the
    /// clip copied last.
    static var copiedShapes: EffectBundle? {
        EditorClipboard.shared.effects.flatMap(shapes(of:))
    }

    /// What of `bundle` belongs in a design: its shapes, its text and what
    /// animates them. Nil when it has no shape.
    private static func shapes(of bundle: EffectBundle) -> EffectBundle? {
        var bundle = bundle
        bundle.effects.removeAll {
            !EffectKind.combinableShapes.contains($0.effect.kind) && !$0.effect.kind.isKeyframing && !$0.effect.kind.animatesText
        }
        return bundle.effects.contains { EffectKind.combinableShapes.contains($0.effect.kind) } ? bundle : nil
    }

    /// Puts the shapes copied in front of those picked, and picks them.
    func paste() {
        guard let bundle = Self.copiedShapes else { return }
        put(bundle, "Paste Shapes")
    }

    /// Puts a copy of one of the project's shapes, from the browser, in front
    /// of those picked, and picks it.
    func add(_ shape: PlacedShape) {
        guard let bundle = hud.project.bundle(ofEffects: nil, fromClip: shape.clipID, in: shape.timelineID).flatMap(Self.shapes(of:)) else { return }
        put(bundle, "Add Shapes")
    }

    private func put(_ bundle: EffectBundle, _ name: String) {
        let stack = stack
        let front = stack.last { picked.contains($0.id) }.flatMap { stack.index(of: $0.id) }.map { stack.shapeBlock(at: $0).upperBound }
        var made: [UUID] = []
        hud.history?.nameNextStep(name)
        hud.onEdit { project in
            let pasted = project.paste(bundle, ontoClip: key.clipID, in: key.timelineID, at: front.map { $0 + 1 })
            made = project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.designedShapes.map(\.id).filter(pasted.contains) ?? []
        }
        if !made.isEmpty { pick(made) }
    }

    /// Hides the shapes, or shows them again when all are hidden.
    func toggleShown(_ ids: Set<UUID>) {
        let shows = !shapes.contains { ids.contains($0.id) && $0.enabled }
        hud.history?.nameNextStep((shows ? "Show Shape" : "Hide Shape") + (ids.count > 1 ? "s" : ""))
        hud.onEdit { project in
            for id in ids { project.editEffect(id, ofClip: key.clipID, in: key.timelineID) { $0.enabled = shows } }
        }
    }

    func rename(_ id: UUID, to name: String) {
        guard let shape = shapes.first(where: { $0.id == id }) else { return }
        let name = name.trimmingCharacters(in: .whitespaces)
        hud.history?.nameNextStep("Rename Shape")
        hud.onEdit { $0.editEffect(id, ofClip: key.clipID, in: key.timelineID) { $0.name = name.isEmpty || name == shape.kind.name ? nil : name } }
    }

    // MARK: Order

    func arrange(_ ids: Set<UUID>, _ arrangement: ShapeArrangement) {
        guard stack.canArrangeShapes(ids, arrangement) else { return }
        reorder(arrangement.name) { $0.arrangeShapes(ids, arrangement) }
    }

    /// To between two others, `gap` of them behind it, and into or out of a
    /// group as `place` says.
    func move(_ ids: Set<UUID>, toGap gap: Int, _ place: ShapeGroupPlace = .automatic) {
        reorder("Reorder Shapes") { $0.moveShapes(ids, toGap: gap, place) }
    }

    private func reorder(_ name: String, _ change: (inout [Effect]) -> Void) {
        var after = stack
        change(&after)
        guard after.map(\.id) != stack.map(\.id) || after.map(\.shapeGroup) != stack.map(\.shapeGroup) else { return }
        hud.history?.nameNextStep(name)
        hud.onEdit { _ = $0.editShapes(ofClip: key.clipID, in: key.timelineID) { change(&$0) } }
    }

    // MARK: Groups

    func group() {
        let picked = picked
        guard stack.whyNotGrouped(picked) == nil else { return }
        edit("Group Shapes") { stack, _ in
            stack.groupShapes(picked)
            return picked
        }
    }

    func ungroup() {
        let picked = picked
        guard stack.whyNotUngrouped(picked) == nil else { return }
        edit("Ungroup Shapes") { stack, _ in
            stack.ungroupShapes(picked)
            return picked
        }
    }

    func rename(group id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let group = stack.shapes(inGroup: id).first?.shapeGroup, group.name != name else { return }
        hud.history?.nameNextStep("Rename Group")
        hud.onEdit { project in
            project.editShapes(ofClip: key.clipID, in: key.timelineID) { stack in
                for index in stack.indices where stack[index].shapeGroup?.id == id { stack[index].shapeGroup?.name = name }
            }
        }
    }

    // MARK: Combining

    func set(_ combining: ShapeCombining, on id: UUID) {
        hud.history?.nameNextStep("\(combining.name) Shapes")
        hud.onEdit { $0.editEffect(id, ofClip: key.clipID, in: key.timelineID) { $0.combining = combining } }
    }

    func combine(_ combining: ShapeCombining) {
        let picked = picked
        edit("\(combining.name) Shapes") { stack, _ in
            stack.combineShapes(picked, by: combining)
            return picked
        }
    }

    func separate() {
        let picked = picked
        edit("Separate Shapes") { stack, _ in
            stack.separateShapes(picked)
            return picked
        }
    }

    func merge() {
        let picked = picked
        edit("Merge Shapes") { stack, time in Set(stack.mergeShapes(picked, at: time)) }
    }

    func divide() {
        let picked = picked
        edit("Divide Shapes") { stack, time in Set(stack.divideShapes(picked, at: time)) }
    }

    // MARK: Paths

    func convertToPath(_ id: UUID) {
        guard let shape = shapes.first(where: { $0.id == id }) else { return }
        var made: UUID?
        edit("Convert to Path") { stack, time in
            made = stack.convertShapeToPath(id, at: time)
            return made.map { [$0] } ?? [id]
        }
        if made == nil {
            RefusalNotice.shared.tell("\u{201C}\(shape.displayName)\u{201D} has no size at the playhead, so there is no outline to make a path from.")
        }
    }

    func joinPaths() {
        let picked = picked
        edit("Join Paths") { stack, time in stack.joinPaths(picked, at: time).map { [$0] } ?? picked }
    }
}

/// What can be done to some of the clip's shapes now, for the menus.
struct ShapeMenuState: Equatable {
    var ids: Set<UUID>
    /// Shapes the clip has.
    var count: Int
    var canArrange: Set<ShapeArrangement>
    var areHidden: Bool
    /// The ways they can be joined.
    var canCombine: Set<ShapeCombining>
    var isCombined: Bool
    var canDivide: Bool
    var canGroup: Bool
    var canUngroup: Bool
    /// Whether Ungroup undoes a group, rather than taking shapes out of one.
    var isWholeGroup: Bool
    /// The one that could be a path, and isn't.
    var convertible: UUID?
    var canJoin: Bool
    var canPaste: Bool

    /// For the shapes `ids`, all of what is `picked` or one that isn't.
    @MainActor
    init(_ ids: Set<UUID>, in actions: ShapeDesignActions) {
        let stack = actions.stack, shapes = actions.shapes.filter { ids.contains($0.id) }
        self.ids = Set(shapes.map(\.id))
        count = actions.shapes.count
        canArrange = Set(ShapeArrangement.allCases.filter { stack.canArrangeShapes(ids, $0) })
        areHidden = !shapes.isEmpty && shapes.allSatisfy { !$0.enabled }
        canCombine = Set(ShapeCombining.joining.filter { stack.whyNotCombined(ids, by: $0) == nil })
        isCombined = stack.hasCombined(ids)
        canDivide = stack.whyNotDivided(ids) == nil
        canGroup = stack.whyNotGrouped(ids) == nil
        canUngroup = stack.whyNotUngrouped(ids) == nil
        isWholeGroup = !stack.wholeShapeGroups(in: ids).isEmpty
        convertible = shapes.count == 1 && Effect.convertibleToPath.contains(shapes[0].kind) ? shapes[0].id : nil
        canJoin = shapes.count == 2 && shapes.allSatisfy { $0.kind == .path } && stack.whyNotJoined(ids) == nil
        canPaste = ShapeDesignActions.copiedShapes != nil
    }
}

/// The Shape Designer's, for the menu bar. Equal to another that shows the
/// same, so an edit that changes none of it doesn't rebuild the menus.
struct ShapeMenu: Equatable {
    let actions: ShapeDesignActions
    let state: ShapeMenuState

    nonisolated static func == (lhs: ShapeMenu, rhs: ShapeMenu) -> Bool {
        lhs.state == rhs.state && lhs.key == rhs.key
    }

    private nonisolated var key: KeyframeDesignerKey { actions.key }

    /// What the Edit menu does while the designer is open.
    @MainActor
    var editActions: EditMenuActions {
        let ids = state.ids, some = !ids.isEmpty
        return EditMenuActions(
            cut: some ? { actions.cut(ids) } : nil,
            copy: some ? { actions.copy(ids) } : nil,
            paste: state.canPaste ? { actions.paste() } : nil,
            duplicate: some ? { actions.duplicate(ids) } : nil,
            delete: some ? { actions.remove(ids) } : nil,
            selectAll: state.count > 0 ? { actions.selectAll() } : nil,
            state: [ids.hashValue, state.count, actions.key.clipID.hashValue] as [Int]
        )
    }
}

private struct ShapeMenuKey: FocusedValueKey { typealias Value = ShapeMenu }
private struct DesignerEditKey: FocusedValueKey { typealias Value = EditMenuActions }

extension FocusedValues {
    /// The Shape Designer's in the window in front; nil while it isn't open.
    var shapeMenu: ShapeMenu? {
        get { self[ShapeMenuKey.self] }
        set { self[ShapeMenuKey.self] = newValue }
    }

    /// What a designer over the editor has for the Edit menu, whatever part
    /// of the window is active.
    var designerEditActions: EditMenuActions? {
        get { self[DesignerEditKey.self] }
        set { self[DesignerEditKey.self] = newValue }
    }
}

/// The items that act on the shapes picked: the Shape menu's, which stands
/// in the Design menu's place while the designer is open, and, after the
/// commands the Edit menu has, the right-click menu's of a shape.
struct ShapeMenuItems: View {
    let menu: ShapeMenu
    /// Whether the keys are its own, as in the menu bar.
    var hasKeys = true

    private var state: ShapeMenuState { menu.state }
    private var actions: ShapeDesignActions { menu.actions }
    /// The right-click menu's may be of a shape that isn't picked, which
    /// what acts on those picked picks first.
    private func onPicked(_ action: () -> Void) {
        if actions.picked != state.ids { actions.pick(actions.shapes.map(\.id).filter(state.ids.contains)) }
        action()
    }

    var body: some View {
        Section("Arrange") {
            ForEach(ShapeArrangement.allCases) { arrangement in
                Button(arrangement.name) { actions.arrange(state.ids, arrangement) }
                    .keyboardShortcut(hasKeys ? arrangement.shortcut : nil)
                    .disabled(!state.canArrange.contains(arrangement))
            }
        }
        Button(state.areHidden ? "Show" : "Hide") { actions.toggleShown(state.ids) }
            .disabled(state.ids.isEmpty)
        Section("Group") {
            Button("Group") { onPicked { actions.group() } }
                .keyboardShortcut(hasKeys ? KeyboardShortcut("g", modifiers: .command) : nil)
                .disabled(!state.canGroup)
            Button(state.isWholeGroup || !state.canUngroup ? "Ungroup" : "Take Out of Group") { onPicked { actions.ungroup() } }
                .keyboardShortcut(hasKeys ? KeyboardShortcut("g", modifiers: [.command, .shift]) : nil)
                .disabled(!state.canUngroup)
        }
        Section("Combine") {
            ForEach(ShapeCombining.joining) { combining in
                Button(combining.name) { onPicked { actions.combine(combining) } }
                    .disabled(!state.canCombine.contains(combining))
            }
            Button("Separate") { onPicked { actions.separate() } }.disabled(!state.isCombined)
            Button("Merge into Paths") { onPicked { actions.merge() } }.disabled(!state.isCombined)
            Button("Divide") { onPicked { actions.divide() } }.disabled(!state.canDivide)
        }
        Section("Path") {
            Button("Convert to Path") { if let id = state.convertible { actions.convertToPath(id) } }
                .disabled(state.convertible == nil)
            Button("Join Paths") { onPicked { actions.joinPaths() } }
                .disabled(!state.canJoin)
        }
    }
}

extension ShapeArrangement {
    /// Illustrator's: Command-] and [ go past one, with Shift past them all.
    var shortcut: KeyboardShortcut {
        KeyboardShortcut(isForward ? "]" : "[", modifiers: self == .toFront || self == .toBack ? [.command, .shift] : .command)
    }
}
