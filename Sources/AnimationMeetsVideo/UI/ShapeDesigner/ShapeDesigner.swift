import CoreMedia
import SwiftUI

/// The Shape Designer (docs/shape-designer.md): a card along the bottom of
/// the editor, under the viewer it leaves working, for the shapes of one
/// clip. Along the top, Play and a loop of the clip, and the tools that
/// draw on the picture; below, the clip's shapes (`ShapeList`), what
/// combines those picked and edits a path's points (`ShapeOperations`), and
/// the settings of the one picked with their keyframes, as the effects
/// panel lists them (`settings`).
struct ShapeDesigner<Settings: View>: View {
    let hud: KeyframeGraphHUDs
    let key: KeyframeDesignerKey
    let effects: EffectsPanelState
    let canvas: ViewerCanvasState
    /// Nil in a picture of the designer.
    var session: KeyframeDesignSession?
    /// The settings of one effect of the clip.
    @ViewBuilder let settings: (UUID) -> Settings

    private var clip: TimelineClip? { hud.project.clipAndLayer(key.clipID, in: key.timelineID)?.clip }

    /// The one whose settings show.
    private func shown(_ shapes: [Effect]) -> UUID? {
        if let id = effects.selectedEffectID, shapes.contains(where: { $0.id == id }) { return id }
        return canvas.shapePicks.ordered(in: shapes.map(\.id)).last ?? shapes.last?.id
    }

    var body: some View {
        let shapes = clip?.designedShapes ?? [], shown = shown(shapes)
        VStack(spacing: 0) {
            EffectDesignerBar(hud: hud, tone: .shapeDesigner, key: key, session: session) { ShapeToolPicker(canvas: canvas) }
            HStack(spacing: 0) {
                ShapeList(hud: hud, key: key, shapes: shapes, canvas: canvas, onPick: { effects.select(effect: $0) })
                    .frame(width: 236)
                Groove(axis: .vertical)
                ShapeOperations(hud: hud, key: key, canvas: canvas, picked: canvas.shapePicks.items, onPick: pick)
                    .frame(width: 248)
                Groove(axis: .vertical)
                if let shown {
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
        // Picked on the picture, in the settings or by drawing it.
        .onChange(of: effects.selectedEffectID, initial: true) { _, id in
            if let id, shapes.contains(where: { $0.id == id }), !canvas.shapePicks.contains(id) { canvas.shapePicks.click(id) }
        }
        .onChange(of: shapes.map(\.id)) { _, ids in
            canvas.shapePicks.keep(only: ids)
            // One drawn is picked before the list has it.
            if let id = effects.selectedEffectID, ids.contains(id) {
                if !canvas.shapePicks.contains(id) { canvas.shapePicks.click(id) }
            } else if let next = canvas.shapePicks.ordered(in: ids).last ?? ids.last {
                if canvas.shapePicks.items.isEmpty { canvas.shapePicks.click(next) }
                effects.select(effect: next)
            }
        }
    }

    /// Picks what an operation made or left, from back to front.
    private func pick(_ ids: [UUID]) {
        canvas.shapePicks.clear()
        canvas.shapePicks.selectAll(in: ids)
        effects.select(effect: ids.last)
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
