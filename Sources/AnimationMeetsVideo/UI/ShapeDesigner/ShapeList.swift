import CoreMedia
import SwiftUI

/// The shapes of the clip in the Shape Designer, the one in front at the
/// top as in Illustrator's Layers panel: each with what it looks like, how
/// it joins the ones under it, and whether it shows.
///
/// A click picks one, Command-click adds one, Shift-click picks up to one,
/// and a double-click renames it. Dragging a row moves the shapes
/// picked in front of others or behind them; from the keyboard the arrows
/// go through the rows, and with Option move the shapes. Everything else is
/// in the right-click menu (`ShapeMenuItems`) and has the designer's keys.
struct ShapeList: View {
    let actions: ShapeDesignActions

    @FocusState private var isFocused: Bool
    /// Where the arrows go on from.
    @State private var cursor: UUID?
    @State private var renaming: UUID?
    /// The rows being dragged and where they would go: how many shapes are
    /// over the line, from the top of the list.
    @State private var dragged: (ids: Set<UUID>, line: Int)?
    @State private var drag = EscapableDrag()

    static let rowHeight: CGFloat = 32
    private static let keys: Set<KeyEquivalent> = [.upArrow, .downArrow]
    private static let space = "ShapeList"

    private var hud: KeyframeGraphHUDs { actions.hud }
    private var canvas: ViewerCanvasState { actions.canvas }

    var body: some View {
        let shapes = actions.shapes, stack = actions.stack, time = hud.sourceTime(of: actions.key, followingPlay: false)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(shapes.reversed()) { shape in row(shape, among: shapes, in: stack, at: time) }
            }
            .overlay(alignment: .topLeading) {
                if let dragged { InsertionLine().offset(y: CGFloat(dragged.line) * Self.rowHeight - 3.5) }
            }
            .coordinateSpace(.named(Self.space))
            .padding(.vertical, Design.Space.tight)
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
        .contextMenu {
            Button("Paste") { actions.paste() }.disabled(ShapeDesignActions.copiedShapes == nil)
            Button("Select All") { actions.selectAll() }.disabled(shapes.isEmpty)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: Self.keys) { press in handle(press) ? .handled : .ignored }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shapes, front to back")
    }

    private func row(_ shape: Effect, among shapes: [Effect], in stack: [Effect], at time: CMTime) -> some View {
        let isPicked = canvas.shapePicks.contains(shape.id), joined = stack.isPainted(byAnother: shape)
        return HStack(spacing: Design.Space.close) {
            ShapeThumbnail(shape: shape, time: time)
                .padding(.leading, joined ? Design.Space.step : 0)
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
        .gesture(dragging(shape.id, count: shapes.count))
        .contextMenu { menu(shape) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shape.displayName)
        .accessibilityValue([shape.enabled ? nil : "hidden", stack.combiningNote(for: shape)].compactMap { $0 }.joined(separator: ", "))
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
    @ViewBuilder private func menu(_ shape: Effect) -> some View {
        let ids = actions.acted(on: shape.id)
        Button("Cut") { actions.cut(ids) }
        Button("Copy") { actions.copy(ids) }
        Button("Paste") { actions.paste() }.disabled(ShapeDesignActions.copiedShapes == nil)
        Button("Duplicate") { actions.duplicate(ids) }
        Button(ids.count > 1 ? "Delete \(ids.count) Shapes" : "Delete") { actions.remove(ids) }
        Divider()
        Button("Rename") { renaming = shape.id }
        Button("Select All") { actions.selectAll() }
        ShapeMenuItems(menu: ShapeMenu(actions: actions, state: ShapeMenuState(ids, in: actions)), hasKeys: false)
    }

    // MARK: Dragging

    private func dragging(_ id: UUID, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard drag.follow(onEscape: { dragged = nil }) else { return }
                if dragged == nil, !canvas.shapePicks.contains(id) { click(id, flags: []) }
                dragged = (actions.acted(on: id), Self.line(at: value.location.y, count: count))
            }
            .onEnded { _ in
                defer { dragged = nil }
                guard drag.end(), let dragged else { return }
                actions.move(dragged.ids, toGap: count - dragged.line)
            }
    }

    /// Between which rows a drag to `y` puts them: the number over it.
    static func line(at y: CGFloat, count: Int) -> Int {
        Int((y / rowHeight).rounded()).clamped(between: 0, and: count)
    }

    // MARK: Picking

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
        let order = actions.shapes.reversed().map(\.id), from = cursor.flatMap { picks.contains($0) ? $0 : nil } ?? picks.ordered(in: order).first
        guard let id = canvas.shapePicks.step(up ? -1 : 1, from: from, extending: press.modifiers.contains(.shift), in: order) else { return false }
        cursor = id
        actions.effects.select(effect: id)
        return true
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
