import CoreMedia
import SwiftUI

/// The shapes of the clip in the Shape Designer, the one in front at the
/// top as in Illustrator's Layers panel: each with what it looks like, how
/// it joins the ones under it, and whether it shows.
///
/// A click picks one, Command-click adds one, Shift-click picks up to one,
/// a double-click renames it, and a click under them picks none. Dragging a row moves the shapes
/// picked in front of others or behind them; from the keyboard the arrows
/// go through the rows, and with Option move the shapes. A group has a row
/// over its shapes', which picks them all, and an arrow that folds them away.
/// Everything else is in the right-click menu (`ShapeMenuItems`) and has the
/// designer's keys.
struct ShapeList: View {
    let actions: ShapeDesignActions

    @FocusState private var isFocused: Bool
    /// Where the arrows go on from: a shape or a group.
    @State private var cursor: UUID?
    @State private var folded: Set<UUID> = []
    @State private var renaming: UUID?
    /// The rows being dragged and where they would go: how many shapes are
    /// over the line, from the top of the list.
    @State private var dragged: (ids: Set<UUID>, line: Int)?
    @State private var drag = EscapableDrag()
    @State private var height: CGFloat = 0

    static let rowHeight: CGFloat = 32
    /// A group's shapes are in from its row by this.
    private static let indent: CGFloat = 16
    private static let keys: Set<KeyEquivalent> = [.upArrow, .downArrow]
    private static let space = "ShapeList"

    private var hud: KeyframeGraphHUDs { actions.hud }
    private var canvas: ViewerCanvasState { actions.canvas }

    var body: some View {
        let shapes = actions.shapes, stack = actions.stack, time = hud.sourceTime(of: actions.key, followingPlay: false)
        let rows = ShapeListRow.rows(of: shapes, folded: folded)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    switch row {
                    case .shape(let shape): self.row(shape, among: shapes, in: stack, at: time, rows: rows)
                    case .group(let group, let members): groupRow(group, members, at: time, rows: rows)
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if let dragged { InsertionLine().offset(y: CGFloat(dragged.line) * Self.rowHeight - 3.5) }
            }
            .coordinateSpace(.named(Self.space))
            .padding(.vertical, Design.Space.tight)
            // Down to the end of the list, under the rows, whose own clicks
            // come first.
            .frame(maxWidth: .infinity, minHeight: height, alignment: .top)
            .contentShape(Rectangle())
            .onTapGesture {
                isFocused = true
                actions.deselect()
            }
        }
        .overlay {
            if shapes.isEmpty {
                Text("No shapes left. Pick one of the tools above and drag on the picture.")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(Design.Space.group)
            }
        }
        .background(Design.Surface.sunken.color)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .contextMenu {
            Button("Paste") { actions.paste() }.disabled(ShapeDesignActions.copiedShapes == nil)
            Button("Select All") { actions.selectAll() }.disabled(shapes.isEmpty)
            Button("Deselect All") { actions.pick([]) }.disabled(actions.picked.isEmpty)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { press in handle(press) ? .handled : .ignored }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shapes, front to back")
    }

    private func row(_ shape: Effect, among shapes: [Effect], in stack: [Effect], at time: CMTime, rows: [ShapeListRow]) -> some View {
        // One that cuts a group is beside it, not in it.
        let isPicked = canvas.shapePicks.contains(shape.id), joined = stack.isPainted(byAnother: shape) && stack.groupCut(by: shape) == nil
        return HStack(spacing: Design.Space.close) {
            ShapeThumbnail(shape: shape, time: time)
                .padding(.leading, (joined ? Design.Space.step : 0) + (shape.shapeGroup == nil ? 0 : Self.indent))
            if renaming == shape.id {
                ShapeNameField(name: shape.displayName) { name in
                    renaming = nil
                    if let name { actions.rename(shape.id, to: name) }
                    isFocused = true
                }
            } else {
                Text(shape.displayName)
                    .font(Design.Typeface.label)
                    .foregroundStyle(shape.enabled ? Design.textPrimary : Design.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if shape.id != shapes.first?.id { combineMenu(shape) }
            Button { actions.toggleShown([shape.id]) } label: { Image(systemName: shape.enabled ? "eye" : "eye.slash") }
                .buttonStyle(.icon)
                .help(shape.enabled ? "Hide this shape" : "Show this shape")
                .accessibilityLabel(shape.enabled ? "Hide \(shape.displayName)" : "Show \(shape.displayName)")
        }
        .padding(.horizontal, Design.Space.step)
        .frame(height: Self.rowHeight)
        .background(isPicked ? Design.accent.opacity(isFocused ? 0.32 : 0.2) : .clear)
        .opacity(dragged?.ids.contains(shape.id) == true ? 0.5 : 1)
        .contentShape(Rectangle())
        // The second click of two is told here rather than by a gesture on
        // the name, which kept the name's clicks and drags from the row.
        .onTapGesture {
            let flags = ClickKeys.current
            click(shape.id, flags: flags)
            if ClickKeys.clickCount == 2, flags.isDisjoint(with: [.command, .shift]) { renaming = shape.id }
        }
        .gesture(dragging(.shape(shape), rows: rows))
        .contextMenu { menu(shape) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shape.displayName)
        .accessibilityValue([shape.enabled ? nil : "hidden", shape.shapeGroup.map { "in \($0.name)" }, stack.combiningNote(for: shape)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityAction { click(shape.id, flags: []) }
        .accessibilityAction(named: isPicked ? "Take Out of Selection" : "Add to Selection") { click(shape.id, flags: .command) }
        .accessibilityActions {
            ForEach(ShapeArrangement.allCases) { arrangement in
                Button(arrangement.name) { actions.arrange(actions.acted(on: shape.id), arrangement) }
            }
            Button("Duplicate") { actions.duplicate(actions.acted(on: shape.id)) }
            Button("Rename") { renaming = shape.id }
            Button("Delete") { actions.remove(actions.acted(on: shape.id)) }
        }
    }

    /// A group's: its arrow, name and eye. A click picks all its shapes.
    private func groupRow(_ group: ShapeGroup, _ members: [Effect], at time: CMTime, rows: [ShapeListRow]) -> some View {
        let ids = Set(members.map(\.id)), isPicked = ids.isSubset(of: canvas.shapePicks.items)
        let isFolded = folded.contains(group.id), isShown = members.contains(where: \.enabled)
        return HStack(spacing: Design.Space.close) {
            Button { fold(group.id) } label: {
                Image(systemName: "chevron.right").rotationEffect(.degrees(isFolded ? 0 : 90))
            }
            .buttonStyle(.icon)
            .help(isFolded ? "Show the group\u{2019}s shapes in the list" : "Fold the group\u{2019}s shapes away")
            .accessibilityLabel(isFolded ? "Unfold \(group.name)" : "Fold \(group.name)")
            if renaming == group.id {
                ShapeNameField(name: group.name) { name in
                    renaming = nil
                    if let name { actions.rename(group: group.id, to: name) }
                    isFocused = true
                }
            } else {
                Text(group.name)
                    .font(Design.Typeface.label)
                    .foregroundStyle(isShown ? Design.textPrimary : Design.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(members.count)")
                    .font(Design.Typeface.label)
                    .foregroundStyle(Design.textTertiary)
            }
            Spacer(minLength: 0)
            Button { actions.toggleShown(ids) } label: { Image(systemName: isShown ? "eye" : "eye.slash") }
                .buttonStyle(.icon)
                .help(isShown ? "Hide this group" : "Show this group")
                .accessibilityLabel(isShown ? "Hide \(group.name)" : "Show \(group.name)")
        }
        .padding(.horizontal, Design.Space.step)
        .frame(height: Self.rowHeight)
        .background(isPicked ? Design.accent.opacity(isFocused ? 0.32 : 0.2) : .clear)
        .opacity(dragged.map { ids.isSubset(of: $0.ids) } == true ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            let flags = ClickKeys.current
            click(group: group.id, members, flags: flags)
            if ClickKeys.clickCount == 2, flags.isDisjoint(with: [.command, .shift]) { renaming = group.id }
        }
        .gesture(dragging(.group(group, members), rows: rows))
        .contextMenu {
            Button(isFolded ? "Unfold" : "Fold") { fold(group.id) }
            Divider()
            if let front = members.last { menu(front, acting: isPicked ? actions.picked : ids, renames: group.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(group.name)
        .accessibilityValue("group of \(members.count)" + (isShown ? "" : ", hidden") + (isFolded ? ", folded" : ""))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityAction { click(group: group.id, members, flags: []) }
        .accessibilityAction(named: isPicked ? "Take Out of Selection" : "Add to Selection") { click(group: group.id, members, flags: .command) }
        .accessibilityActions {
            ForEach(ShapeArrangement.allCases) { arrangement in
                Button(arrangement.name) { actions.arrange(ids, arrangement) }
            }
            Button("Ungroup") {
                click(group: group.id, members, flags: [])
                actions.ungroup()
            }
            Button("Duplicate") { actions.duplicate(ids) }
            Button("Rename") { renaming = group.id }
            Button("Delete") { actions.remove(ids) }
        }
    }

    private func fold(_ group: UUID) {
        if folded.remove(group) == nil { folded.insert(group) }
    }

    /// How it joins those under it, as its Combine setting.
    private func combineMenu(_ shape: Effect) -> some View {
        let combining = shape.combining, canCombine = shape.isCombinableShape
        return Menu {
            Picker("Combine", selection: Binding(get: { combining }, set: { actions.set($0, on: shape.id) })) {
                ForEach(ShapeCombining.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            PanelGlyphView(
                glyph: .drawn { StrokeGlyphs.combining(combining, &$0, $1, $2) },
                ink: combining == .separate ? Design.textTertiary : Design.textPrimary
            )
        }
        .menuStyle(.button)
        .buttonStyle(.icon)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!canCombine)
        .help(canCombine ? "How it joins the shape under it: \(combining.name)" : "An open path has no inside to combine")
        .accessibilityLabel("Combine \(shape.displayName)")
        .accessibilityValue(combining.name)
    }

    /// A right-click acts on those picked, or on the shape under it alone
    /// when it isn't one.
    @ViewBuilder private func menu(_ shape: Effect, acting: Set<UUID>? = nil, renames: UUID? = nil) -> some View {
        let ids = acting ?? actions.acted(on: shape.id)
        Button("Cut") { actions.cut(ids) }
        Button("Copy") { actions.copy(ids) }
        Button("Paste") { actions.paste() }.disabled(ShapeDesignActions.copiedShapes == nil)
        Button("Duplicate") { actions.duplicate(ids) }
        Button(ids.count > 1 ? "Delete \(ids.count) Shapes" : "Delete") { actions.remove(ids) }
        Divider()
        Button("Rename") { renaming = renames ?? shape.id }
        Button("Select All") { actions.selectAll() }
        ShapeMenuItems(menu: ShapeMenu(actions: actions, state: ShapeMenuState(ids, in: actions)), hasKeys: false)
    }

    // MARK: Dragging

    private func dragging(_ row: ShapeListRow, rows: [ShapeListRow]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard drag.follow(onEscape: { dragged = nil }) else { return }
                let ids = Set(row.shapes.map(\.id))
                if dragged == nil, !ids.isSubset(of: canvas.shapePicks.items) { click(row, flags: []) }
                dragged = (ids.isSubset(of: actions.picked) ? actions.picked : ids, Self.line(at: value.location.y, count: rows.count))
            }
            .onEnded { _ in
                defer { dragged = nil }
                guard drag.end(), let dragged else { return }
                let to = ShapeListRow.place(ofLine: dragged.line, in: rows, moving: dragged.ids)
                actions.move(dragged.ids, toGap: to.gap, to.group)
            }
    }

    /// Between which rows a drag to `y` puts them: the number over it.
    static func line(at y: CGFloat, count: Int) -> Int {
        Int((y / rowHeight).rounded()).clamped(between: 0, and: count)
    }

    // MARK: Picking

    private func click(_ row: ShapeListRow, flags: NSEvent.ModifierFlags) {
        switch row {
        case .shape(let shape): click(shape.id, flags: flags)
        case .group(let group, let members): click(group: group.id, members, flags: flags)
        }
    }

    private func click(group: UUID, _ members: [Effect], flags: NSEvent.ModifierFlags) {
        isFocused = true
        let order = actions.shapes.map(\.id), ids = members.map(\.id)
        canvas.shapePicks.clickAll(ids, adding: flags.contains(.command), extending: flags.contains(.shift), in: order)
        cursor = group
        let picked = canvas.shapePicks.ordered(in: order)
        if let shown = ids.last(where: picked.contains) ?? picked.last { actions.effects.select(effect: shown) }
    }

    private func click(_ id: UUID, flags: NSEvent.ModifierFlags) {
        isFocused = true
        let order = actions.shapes.map(\.id)
        if flags.contains(.command) {
            canvas.shapePicks.commandClick(id)
        } else if flags.contains(.shift) {
            canvas.shapePicks.shiftClick(id, in: order)
        } else {
            canvas.shapePicks.click(id)
        }
        cursor = id
        if let shown = canvas.shapePicks.contains(id) ? id : canvas.shapePicks.ordered(in: order).last { actions.effects.select(effect: shown) }
    }

    private func handle(_ press: KeyPress) -> Bool {
        let up = press.key == .upArrow, picks = canvas.shapePicks
        if press.modifiers.contains(.option) {
            guard !picks.items.isEmpty else { return false }
            let all = press.modifiers.contains(.shift)
            actions.arrange(picks.items, up ? (all ? .toFront : .forward) : (all ? .toBack : .backward))
            return true
        }
        let rows = ShapeListRow.rows(of: actions.shapes, folded: folded)
        if !press.modifiers.contains(.shift) {
            let at = rows.firstIndex { $0.id == cursor && $0.shapes.allSatisfy { picks.contains($0.id) } }
                ?? rows.firstIndex { $0.shapes.allSatisfy { picks.contains($0.id) } }
            guard !rows.isEmpty else { return false }
            click(rows[((at ?? (up ? rows.count : -1)) + (up ? -1 : 1)).clamped(between: 0, and: rows.count - 1)], flags: [])
            return true
        }
        let order = actions.shapes.reversed().map(\.id), from = cursor.flatMap { picks.contains($0) ? $0 : nil } ?? picks.ordered(in: order).first
        guard let id = canvas.shapePicks.step(up ? -1 : 1, from: from, extending: true, in: order) else { return false }
        cursor = id
        actions.effects.select(effect: id)
        return true
    }
}

/// A row of the list: a shape, or a group over its shapes.
enum ShapeListRow: Identifiable {
    case shape(Effect)
    /// With its shapes, from the back.
    case group(ShapeGroup, [Effect])

    var id: UUID {
        switch self {
        case .shape(let shape): shape.id
        case .group(let group, _): group.id
        }
    }

    /// Those a click on it picks.
    var shapes: [Effect] {
        switch self {
        case .shape(let shape): [shape]
        case .group(_, let members): members
        }
    }

    /// The rows for `shapes`, which are from the back, front first; those of
    /// the groups `folded` left out.
    static func rows(of shapes: [Effect], folded: Set<UUID>) -> [ShapeListRow] {
        var rows: [ShapeListRow] = [], begun: Set<UUID> = []
        for shape in shapes.reversed() {
            if let group = shape.shapeGroup, begun.insert(group.id).inserted {
                rows.append(.group(group, shapes.filter { $0.shapeGroup?.id == group.id }))
            }
            if shape.shapeGroup.map({ folded.contains($0.id) }) != true { rows.append(.shape(shape)) }
        }
        return rows
    }

    /// What dropping the shapes `ids` on the line under `line` rows does:
    /// how many shapes are then behind them, and which group they are in.
    /// Under a group's row or between two of its shapes is in it; under its
    /// last shape is too for its own, and out of it for others.
    static func place(ofLine line: Int, in rows: [ShapeListRow], moving ids: Set<UUID>) -> (gap: Int, group: ShapeGroupPlace) {
        let line = line.clamped(between: 0, and: rows.count)
        // A group's row stands for its shapes only while they are folded.
        func own(_ index: Int) -> Int {
            guard case .group(let group, let members) = rows[index] else { return 1 }
            return isOpen(index, group) ? 0 : members.count
        }
        func isOpen(_ index: Int, _ group: ShapeGroup) -> Bool {
            index + 1 < rows.count && { if case .shape(let shape) = rows[index + 1] { shape.shapeGroup?.id == group.id } else { false } }()
        }
        let gap = (line..<rows.count).reduce(0) { $0 + own($1) }
        guard line > 0 else { return (gap, .outside) }
        var over: UUID?
        switch rows[line - 1] {
        case .group(let group, _): over = isOpen(line - 1, group) ? group.id : nil
        case .shape(let shape): over = shape.shapeGroup?.id
        }
        guard let over else { return (gap, .outside) }
        if line < rows.count, case .shape(let under) = rows[line], under.shapeGroup?.id == over { return (gap, .into(over)) }
        let moved = rows.flatMap(\.shapes).filter { ids.contains($0.id) }
        return (gap, moved.allSatisfy { $0.shapeGroup?.id == over } ? .into(over) : .outside)
    }
}

/// A shape's name being typed: Return or a click elsewhere takes it, and
/// Escape leaves it as it was.
private struct ShapeNameField: View {
    let name: String
    /// Given nil when it was left.
    let onEnd: (String?) -> Void

    @State private var draft = ""
    @State private var isOver = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Name", text: $draft)
            .textFieldStyle(.plain)
            .font(Design.Typeface.label)
            .focused($isFocused)
            .onSubmit { end(draft) }
            .onExitCommand { end(nil) }
            .onChange(of: isFocused) { _, focused in if !focused { end(draft) } }
            .onAppear {
                draft = name
                isFocused = true
            }
            .accessibilityLabel("Shape name")
    }

    private func end(_ name: String?) {
        guard !isOver else { return }
        isOver = true
        onEnd(name)
    }
}

/// A shape's outline, filled or drawn as a line, fitted to a small well.
struct ShapeThumbnail: View {
    let shape: Effect
    /// In the clip's source time.
    let time: CMTime

    var body: some View {
        Canvas { context, size in
            guard let outline = ShapeStep(shape, at: time, center: .zero)?.path else { return }
            let box = outline.boundingBoxOfPath
            guard !box.isNull, !box.isInfinite, max(box.width, box.height) > 0 else { return }
            let room = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
            let scale = min(room.width / max(box.width, 0.001), room.height / max(box.height, 0.001))
            let fitted = Path(outline).applying(
                CGAffineTransform(translationX: room.midX, y: room.midY).scaledBy(x: scale, y: scale).translatedBy(x: -box.midX, y: -box.midY)
            )
            let ink = GraphicsContext.Shading.color(Design.textPrimary.opacity(shape.enabled ? 0.85 : 0.35))
            if shape.isCombinableShape { context.fill(fitted, with: ink) } else { context.stroke(fitted, with: ink, lineWidth: 1.25) }
        }
        .frame(width: 32, height: 24)
        .background(Design.Surface.well.color, in: RoundedRectangle(cornerRadius: Design.Radius.control))
        .decorative()
    }
}
