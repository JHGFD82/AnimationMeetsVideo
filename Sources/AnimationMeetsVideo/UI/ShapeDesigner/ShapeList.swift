import CoreMedia
import SwiftUI

/// The shapes of the clip in the Shape Designer, in the order
/// they are drawn, as the effects panel lists them: each with
/// what it looks like, how it joins the ones over it, and whether it shows.
/// A click picks one, Command-click adds one, Shift-click picks up to one;
/// the arrows go through them, with Option they move the one picked
/// back and forward, and Delete removes those picked.
struct ShapeList: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let shapes: [Effect]
    let canvas: ViewerCanvasState
    /// The one whose settings are wanted.
    let onPick: (UUID) -> Void

    @FocusState private var isFocused: Bool
    /// Where the arrows go on from.
    @State private var cursor: UUID?

    private static let keys: Set<KeyEquivalent> = [.upArrow, .downArrow, .delete, .deleteForward]

    private var order: [UUID] { shapes.map(\.id) }
    private var stack: [Effect] { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip.effects ?? [] }

    var body: some View {
        let stack = stack, time = hud.sourceTime(of: key, followingPlay: false)
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(shapes) { shape in row(shape, in: stack, at: time) }
            }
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
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .claimsKeys(Self.keys, while: $isFocused)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in handle(press) ? .handled : .ignored }
        .onDeleteKey(while: isFocused) {
            guard !canvas.shapePicks.items.isEmpty else { return false }
            remove(canvas.shapePicks.items)
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shapes, back to front")
    }

    private func row(_ shape: Effect, in stack: [Effect], at time: CMTime) -> some View {
        let isPicked = canvas.shapePicks.contains(shape.id), joined = stack.isPainted(byAnother: shape)
        return HStack(spacing: Design.Space.close) {
            ShapeThumbnail(shape: shape, time: time)
                .padding(.leading, joined ? Design.Space.step : 0)
            Text(shape.displayName)
                .font(Design.Typeface.label)
                .foregroundStyle(shape.enabled ? Design.textPrimary : Design.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if shape.id != shapes.first?.id { combineMenu(shape) }
            Button { toggle(shape) } label: { Image(systemName: shape.enabled ? "eye" : "eye.slash") }
                .buttonStyle(.icon)
                .help(shape.enabled ? "Hide this shape" : "Show this shape")
                .accessibilityLabel(shape.enabled ? "Hide \(shape.displayName)" : "Show \(shape.displayName)")
        }
        .padding(.horizontal, Design.Space.step)
        .frame(minHeight: 32)
        .background(isPicked ? Design.accent.opacity(isFocused ? 0.32 : 0.2) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { click(shape.id, flags: ClickKeys.current) }
        .contextMenu { menu(shape) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shape.displayName)
        .accessibilityValue([shape.enabled ? nil : "hidden", stack.combiningNote(for: shape)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityAction { click(shape.id, flags: []) }
        .accessibilityAction(named: isPicked ? "Take Out of Selection" : "Add to Selection") { click(shape.id, flags: .command) }
        .accessibilityAction(named: "Bring Forward") { move(shape.id, forward: true) }
        .accessibilityAction(named: "Send Backward") { move(shape.id, forward: false) }
        .accessibilityAction(named: "Remove") { remove([shape.id]) }
    }

    /// How it joins those over it, as its Combine setting.
    private func combineMenu(_ shape: Effect) -> some View {
        let combining = shape.combining, canCombine = shape.isCombinableShape
        return Menu {
            Picker("Combine", selection: Binding(get: { combining }, set: { set($0, on: shape) })) {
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
        .help(canCombine ? "How it joins the shape above it: \(combining.name)" : "An open path has no inside to combine")
        .accessibilityLabel("Combine \(shape.displayName)")
        .accessibilityValue(combining.name)
    }

    @ViewBuilder private func menu(_ shape: Effect) -> some View {
        let acted = canvas.shapePicks.contains(shape.id) ? canvas.shapePicks.items : [shape.id]
        Button("Bring Forward") { move(shape.id, forward: true) }.disabled(shape.id == shapes.last?.id)
        Button("Send Backward") { move(shape.id, forward: false) }.disabled(shape.id == shapes.first?.id)
        Divider()
        Button("Select All Shapes") { selectAll() }
        Divider()
        Button(acted.count > 1 ? "Remove \(acted.count) Shapes" : "Remove") { remove(acted) }
    }

    // MARK: Picking

    private func click(_ id: UUID, flags: NSEvent.ModifierFlags) {
        isFocused = true
        if flags.contains(.command) {
            canvas.shapePicks.commandClick(id)
        } else if flags.contains(.shift) {
            canvas.shapePicks.shiftClick(id, in: order)
        } else {
            canvas.shapePicks.click(id)
        }
        cursor = id
        if canvas.shapePicks.contains(id) { onPick(id) } else if let other = canvas.shapePicks.ordered(in: order).last { onPick(other) }
    }

    private func selectAll() {
        canvas.shapePicks.selectAll(in: order)
        if let front = order.last { onPick(front) }
    }

    private func handle(_ press: KeyPress) -> Bool {
        switch press.key {
        case .upArrow, .downArrow:
            let up = press.key == .upArrow
            if press.modifiers.contains(.option) {
                guard let id = cursor ?? canvas.shapePicks.ordered(in: order).last else { return false }
                move(id, forward: !up)
                return true
            }
            guard let id = canvas.shapePicks.step(up ? -1 : 1, from: cursor, extending: press.modifiers.contains(.shift), in: order) else { return false }
            cursor = id
            onPick(id)
            return true
        default: return false
        }
    }

    // MARK: Editing

    private func toggle(_ shape: Effect) {
        hud.history?.nameNextStep(shape.enabled ? "Hide Shape" : "Show Shape")
        hud.onEdit { $0.editEffect(shape.id, ofClip: key.clipID, in: key.timelineID) { $0.enabled.toggle() } }
    }

    private func set(_ combining: ShapeCombining, on shape: Effect) {
        hud.history?.nameNextStep("\(combining.name) Shapes")
        hud.onEdit { $0.editEffect(shape.id, ofClip: key.clipID, in: key.timelineID) { $0.combining = combining } }
    }

    private func move(_ id: UUID, forward: Bool) {
        hud.history?.nameNextStep(forward ? "Bring Forward" : "Send Backward")
        hud.onEdit { _ = $0.editShapes(ofClip: key.clipID, in: key.timelineID) { $0.moveShape(id, forward: forward) } }
    }

    private func remove(_ ids: Set<UUID>) {
        hud.history?.nameNextStep(ids.count > 1 ? "Remove Shapes" : "Remove Shape")
        hud.onEdit { project in
            for id in ids { project.removeEffect(id, fromClip: key.clipID, in: key.timelineID) }
        }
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
