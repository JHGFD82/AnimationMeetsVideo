import CoreMedia
import SwiftUI

/// The Shape Designer (docs/shape-designer.md): a card along the bottom of
/// the editor, under the viewer it leaves working, for the shapes of one
/// clip. Along the top, Play and a loop of the clip, the tools that draw on
/// the picture, what combines the shapes picked (`ShapeCombineBar`) and what
/// edits a path's points (`ShapePointsButton`); below, the clip's shapes
/// (`ShapeList`) and the settings of the one picked with their keyframes
/// under the designer's timeline, as the effects panel lists them
/// (`settings`). The keys act on the shapes whichever part was clicked last
/// (`handleKey`).
struct ShapeDesigner<Settings: View>: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let effects: EffectsPanelState
    let canvas: ViewerCanvasState
    let playhead: PlayheadState
    /// The settings of one effect of the clip.
    @ViewBuilder let settings: (UUID) -> Settings

    @Environment(ActivePanel.self) private var activePanel: ActivePanel?

    /// The least width of the settings' controls: room for a gradient's
    /// stops and colors.
    static var controlWidth: CGFloat { 400 }

    private var actions: ShapeDesignActions { ShapeDesignActions(hud: hud, key: key, canvas: canvas, effects: effects) }

    /// The one whose settings show; none with nothing picked.
    private func shown(_ shapes: [Effect]) -> UUID? {
        if let id = effects.selectedEffectID, shapes.contains(where: { $0.id == id }) { return id }
        return canvas.shapePicks.ordered(in: shapes.map(\.id)).last
    }

    var body: some View {
        let actions = actions, shapes = actions.shapes, shown = shown(shapes)
        VStack(spacing: 0) {
            EffectDesignerBar(hud: hud, tone: .shapeDesigner, key: key, showsTime: shown == nil) {
                ShapeToolPicker(canvas: canvas)
                PanelTrack {
                    PanelSegmentButton(
                        glyph: .symbol(EffectKind.text.systemImage), name: "Add Text", isOn: false,
                        help: "Add text in front of the shapes: its letters are an outline to combine with them, and stay text to edit"
                    ) { actions.addText() }
                }
                .fixedSize()
                Groove(axis: .vertical).frame(height: 18)
                ShapeCombineBar(actions: actions)
                ShapeGroupButton(actions: actions)
                ShapePointsButton(actions: actions)
            }
            HStack(spacing: 0) {
                ShapeList(actions: actions)
                    .frame(width: 210)
                Groove(axis: .vertical)
                if let clip = actions.clip, let shown, let text = shapes.first(where: { $0.id == shown && $0.kind == .text }) {
                    // The words and their font, as the Text Designer has them.
                    TextDesignerText(hud: hud, key: key, text: text, clip: clip, effects: effects, playhead: playhead, settings: settings)
                        .id(shown)
                } else if let shown {
                    settings(shown)
                        .id(shown)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("Pick a shape to change its size, color and stroke.")
                        .font(Design.Typeface.label)
                        .foregroundStyle(Design.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Design.Surface.base.color)
        .toolEdge(.shapeDesigner)
        .background(KeyPressMonitor(handler: handleKey))
        .background { ShapeMenuPublisher(actions: actions) }
        // Picked on the picture, in the settings or by drawing it.
        .onChange(of: effects.selectedEffectID, initial: true) { _, id in
            if let id, shapes.contains(where: { $0.id == id }), !canvas.shapePicks.contains(id) { canvas.shapePicks.click(id) }
        }
        .onChange(of: shapes.map(\.id)) { before, ids in
            // With nothing picked, nothing is until something is made.
            let hadPicks = !canvas.shapePicks.items.isEmpty || before.isEmpty
            canvas.shapePicks.keep(only: ids)
            // One drawn is picked before the list has it.
            if let id = effects.selectedEffectID, ids.contains(id) {
                if !canvas.shapePicks.contains(id) { canvas.shapePicks.click(id) }
            } else if hadPicks, let next = canvas.shapePicks.ordered(in: ids).last ?? ids.last {
                if canvas.shapePicks.items.isEmpty { canvas.shapePicks.click(next) }
                effects.select(effect: next)
            }
        }
    }

    // MARK: Keys

    /// The designer's keys, heard whichever part of it or of the viewer was
    /// clicked last, but for what the settings or a path's points have
    /// picked: ⌘X, ⌘C, ⌘V, ⌘D, Delete and ⌘A for the shapes, ⌘G and ⇧⌘G
    /// to group and ungroup them, ⌘] and ⌘[ to arrange them, and the tools' own (P, ⇧S, and Escape for the arrow),
    /// which the viewer hears itself while it is the active part.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard !DragEscape.isActive, !ValueDragSession.isActive else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let typed = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let isInSettings = activePanel?.current == .sidePanel
        let settingsHaveSome = isInSettings && (!effects.keyframes.isEmpty || effects.selectedControlID != nil)
        let actions = actions, picked = actions.picked
        if [51, 117].contains(event.keyCode), flags.isEmpty {
            guard !picked.isEmpty, !settingsHaveSome else { return false }
            actions.remove(picked)
            return true
        }
        // By what is typed: Shift makes { and } of the brackets.
        if flags.contains(.command), flags.isDisjoint(with: [.option, .control]), ["[", "]", "{", "}"].contains(typed) {
            let forward = typed == "]" || typed == "}", all = flags.contains(.shift)
            actions.arrange(picked, forward ? (all ? .toFront : .forward) : (all ? .toBack : .backward))
            return true
        }
        switch (typed, flags) {
        case ("x", .command) where !settingsHaveSome && !picked.isEmpty: actions.cut(picked)
        case ("c", .command) where !settingsHaveSome && !picked.isEmpty: actions.copy(picked)
        case ("v", .command) where ShapeDesignActions.copiedShapes != nil: actions.paste()
        case ("d", .command) where !picked.isEmpty: actions.duplicate(picked)
        case ("g", .command): actions.group()
        case ("g", [.command, .shift]): actions.ungroup()
        case ("a", .command):
            // The points of a path in the viewer, or the keyframes in the
            // settings' lanes once one is picked.
            if !isInSettings, effects.selectedEffectID.flatMap({ id in actions.shapes.first { $0.id == id } })?.kind == .path { return false }
            if isInSettings, !effects.keyframes.isEmpty { return false }
            actions.selectAll()
        case ("p", []) where isInSettings: canvas.pick(canvas.tool == .pen ? .arrow : .pen, mode: .shape)
        case ("s", .shift) where isInSettings: canvas.pick(canvas.tool == .shape ? .arrow : .shape)
        case _ where event.keyCode == 53 && flags.isEmpty && isInSettings && canvas.tool != .arrow && effects.keyframes.isEmpty:
            canvas.pick(.arrow)
        default: return false
        }
        return true
    }
}

/// Publishes the Shape menu, and what the Edit menu does in the designer. A
/// view of its own, since it reads all that decides what the menus offer.
private struct ShapeMenuPublisher: View {
    let actions: ShapeDesignActions

    var body: some View {
        let menu = ShapeMenu(actions: actions, state: ShapeMenuState(actions.picked, in: actions))
        Color.clear
            .focusedSceneValue(\.shapeMenu, menu)
            .focusedSceneValue(\.designerEditActions, menu.editActions)
            .accessibilityHidden(true)
    }
}

/// The tools for the picture: the arrow, the pen, and the shapes drawn by
/// dragging, as one choice.
struct ShapeToolPicker: View {
    let canvas: ViewerCanvasState

    enum Tool: Hashable {
        case arrow, pen
        case shape(EffectKind)
    }

    private var tool: Tool? {
        switch canvas.tool {
        case .arrow: .arrow
        case .pen: .pen
        case .shape: .shape(canvas.drawnShape)
        default: nil
        }
    }

    var body: some View {
        PanelSegmentedPicker(
            name: "Tool",
            segments: [
                PanelSegment(value: Tool?.some(.arrow), glyph: .symbol(ViewerTool.arrow.systemImage), name: "Arrow: move and size shapes, and pick points"),
                PanelSegment(value: .some(.pen), glyph: .symbol(ViewerTool.pen.systemImage), name: "Pen (P): draw a path point by point"),
            ] + ShapeDrawing.kinds.map { kind in
                PanelSegment(value: .some(.shape(kind)), glyph: .symbol(kind.systemImage), name: "\(kind.name): drag on the picture to draw one")
            },
            selection: tool
        ) { picked in
            switch picked {
            case .pen: canvas.pick(.pen, mode: .shape)
            case .shape(let kind):
                canvas.drawnShape = kind
                canvas.pick(.shape)
            default: canvas.pick(.arrow)
            }
        }
    }
}
